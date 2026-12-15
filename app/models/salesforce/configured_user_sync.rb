# frozen_string_literal: true

module Salesforce
  class ConfiguredUserSync
    SYNC_LOCK_VALIDITY = 5.minutes

    def self.validate_mappings!(configuration, fields)
      DiscourseCrm::FieldMapping.validate!(
        configuration.mappings,
        fields,
        email_field: "Email",
        required_fields: Person.for_object(configuration.object)::REQUIRED_MAPPING_FIELDS,
      )
    end

    def self.sync(configuration_id, user_id, reason: nil)
      return unless DiscourseCrm::SyncConfiguration.enabled?
      DistributedMutex.synchronize(
        "salesforce_person_create_#{user_id}",
        validity: SYNC_LOCK_VALIDITY,
      ) do
        configuration =
          DiscourseCrm::SyncConfiguration.active.outbound.find_by(id: configuration_id)
        unless configuration&.provider == "salesforce" && configuration.reason_enabled?(reason)
          return
        end
        user = User.find_by(id: user_id)
        unless user && DiscourseCrm::UserEligibility.auto_create_eligible?(user) &&
                 DiscourseCrm::UserEligibility.email_verified?(user)
          return
        end
        unless GroupUser.exists?(
                 group_id: configuration.configuration_groups.select(:group_id),
                 user_id: user.id,
               )
          return
        end
        new(configuration, user).sync(skip_unchanged: reason == "change")
      end
    end

    def initialize(configuration, user, api: nil, source_data: nil)
      @configuration = configuration
      @user = user
      @person = Person.for_object(configuration.object)
      @api = api || Api.new
      @source_data = source_data
    end

    def sync(skip_unchanged: false)
      if @configuration.connection_changed?
        raise Discourse::InvalidParameters.new(:salesforce_instance_url)
      end
      return if converted_lead_link?
      fingerprint = source_fingerprint
      return if skip_unchanged && sync_state&.synced?(fingerprint)
      fields = @api.cached_writable_fields(@configuration.object)
      self.class.validate_mappings!(@configuration, fields)
      record = existing_record
      return if record == :converted_lead
      return if record == :conversion_error
      if record.nil? && existing_contact_for_lead?
        SyncActivity.record_existing_contact(@configuration, @user.id)
        return
      end
      values = mapped_values(fields, record)
      if record
        id = record.fetch("Id")
        save_link(id)
        @api.patch("sobjects/#{@configuration.object}/#{id}", values) if values.present?
      else
        id =
          @api.post(
            "sobjects/#{@configuration.object}",
            values.merge("Email" => @user.email),
          ).fetch("id")
      end
      complete(id, created: record.nil?, changed: values.present?, fingerprint: fingerprint)
    end

    def complete(id, created:, changed: true, fingerprint: nil)
      save_link(id)
      @person.link!(@user, id, created: created)
      if fingerprint
        DiscourseCrm::SyncState.store(@configuration.id, @user.id, fingerprint: fingerprint)
      else
        DiscourseCrm::SyncState.where(
          configuration_id: @configuration.id,
          user_id: @user.id,
        ).update_all(fingerprint: nil)
      end
      SyncActivity.record_write(@configuration, @user.id, created: created, changed: changed)
    end

    def reconcile_converted_lead(record)
      contact_id = record["ConvertedContactId"]
      if contact_id.blank?
        return(
          conversion_reconciliation_failed(
            "Converted Lead #{record["Id"]} has no accessible Contact ID",
          )
        )
      end

      if conversion_link_conflict?(record, contact_id)
        return(
          conversion_reconciliation_failed(
            "Converted Lead #{record["Id"]} conflicts with an existing Salesforce Contact or Lead link",
          )
        )
      end

      UserCustomField.transaction do
        DiscourseCrm::RecordLink.mark_converted!(
          **link_scope(object: "Lead"),
          external_id: record["Id"],
          to_object: "Contact",
          to_id: contact_id,
        )
        DiscourseCrm::RecordLink.link!(
          **link_scope(object: "Contact"),
          external_id: contact_id,
          converted_from_id: record["Id"],
        )
        @user.salesforce_lead_id = nil if @user.salesforce_lead_id == record["Id"]
        Contact.link!(@user, contact_id, created: false)
        @configuration.record_result(@user.id, reason: "reconciled")
      end
      true
    end

    def mapped_values(fields, record)
      DiscourseCrm::FieldMapping
        .new(@configuration.mappings, fields) { |source| source_value(source) }
        .values(record)
    end

    def save_link(id)
      DiscourseCrm::RecordLink.link!(**link_scope, external_id: id)
    end

    private

    def existing_contact_for_lead?
      @person == Lead && Contact.find_by_email(@user.email, api: @api).present?
    end

    def link_scope(object: @configuration.object)
      {
        provider: @configuration.provider,
        account: @configuration.account,
        object: object,
        user_id: @user.id,
      }
    end

    def sync_state
      DiscourseCrm::SyncState.find_by(configuration_id: @configuration.id, user_id: @user.id)
    end

    def source_fingerprint
      source_data.fingerprint(
        @user,
        context: {
          instance: SiteSetting.salesforce_instance_url,
          object: @configuration.object,
          mappings: @configuration.mappings,
        },
      )
    end

    def existing_record
      link = @configuration.record_link_for(@user.id)
      record = linked_record(link) if link
      if @person == Lead && record && record["IsConverted"] == true
        return reconcile_converted_lead(record) ? :converted_lead : :conversion_error
      end
      fields = @configuration.mappings.map { |mapping| mapping["destination"] }
      record ||= @person.find_by_email(@user.email, fields: fields, require_unique: true, api: @api)
      if @person == Lead && record.nil?
        converted_lead = Lead.find_converted_by_email(@user.email, api: @api)
        if converted_lead
          return reconcile_converted_lead(converted_lead) ? :converted_lead : :conversion_error
        end
      end
      record
    end

    def converted_lead_link?
      return false unless @person == Lead
      return false unless @configuration.record_link_for(@user.id)&.converted?

      SyncActivity.record_converted_lead(@configuration, @user.id)
      true
    end

    class MissingLinkedRecord < Salesforce::InvalidApiResponse
    end

    def linked_record(link)
      @api.get("sobjects/#{@configuration.object}/#{link.external_id}")
    rescue Salesforce::InvalidApiResponse => error
      id = link.external_id
      raise unless error.status == 404 && Associations::ID_PATTERN.match?(id)
      fields = @person == Contact ? "MasterRecordId" : "IsConverted, ConvertedContactId"
      query = "SELECT Id, IsDeleted, #{fields} FROM #{@person::OBJECT_NAME} WHERE Id = '#{id}'"
      records = @api.get("queryAll/?q=#{CGI.escape(query)}").fetch("records")
      record = records.find { |row| row["Id"].to_s.first(15) == id.first(15) }
      raise MissingLinkedRecord.new("Linked record unavailable", status: 404) unless record
      return record if @person == Lead && record["IsConverted"] == true
      raise error unless record["IsDeleted"] == true
      if @person == Contact
        raise error unless record.fetch("MasterRecordId").nil?
      else
        raise error unless record["IsConverted"] == false
      end
      nil
    end

    def conversion_link_conflict?(record, contact_id)
      current_lead =
        DiscourseCrm::RecordLink.find_by(**link_scope(object: "Lead"), direction: "outbound")
      current_contact =
        DiscourseCrm::RecordLink.find_by(**link_scope(object: "Contact"), direction: "outbound")
      legacy_lead_id = @user.salesforce_lead_id
      legacy_contact_id = @user.salesforce_contact_id

      (current_lead && current_lead.external_id != record["Id"]) ||
        (current_contact && current_contact.external_id != contact_id) ||
        (legacy_lead_id.present? && legacy_lead_id != record["Id"]) ||
        (legacy_contact_id.present? && legacy_contact_id != contact_id)
    end

    def conversion_reconciliation_failed(message)
      @conversion_error = LeadConversionReconciliationError.new(message)
      Rails.logger.warn(
        "Skipping converted Salesforce Lead reconciliation for Discourse user #{@user.id}: #{message}",
      )
      SyncActivity.record_failure(@configuration, @user.id, @conversion_error)
      false
    end

    def source_data
      @source_data ||= DiscourseCrm::UserSyncSources.new(@configuration.mappings, [@user])
    end

    def source_value(source)
      source_data.value(source, @user)
    end
  end
end
