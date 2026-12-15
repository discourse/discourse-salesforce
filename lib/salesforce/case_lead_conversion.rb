# frozen_string_literal: true

module Salesforce
  class CaseLeadConversion
    def self.status(api)
      api
        .query(
          "SELECT MasterLabel FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1",
        )
        .fetch("records")
        .first
        &.fetch("MasterLabel")
    end

    # Called under the author's person-sync lock after checking for a matching Contact.
    def self.convert!(user, post, configuration, acting_user:)
      return unless DiscourseCrm::UserEligibility.email_verified?(user)
      unless Salesforce.leads_enabled?
        raise Discourse::InvalidParameters.new(:salesforce_leads_enabled)
      end

      api = Api.new
      if configuration.connection_changed?
        raise Discourse::InvalidParameters.new(:salesforce_instance_url)
      end
      lead = Lead.find_by_email(user.email, require_unique: true, api:)
      return unless lead

      lead_id = lead.fetch("Id")
      unless Associations::ID_PATTERN.match?(lead_id.to_s) && lead_id.start_with?("00Q")
        raise InvalidApiResponse, "Invalid Salesforce Lead ID"
      end
      scope = { provider: "salesforce", account: configuration.account, user_id: user.id }
      existing = DiscourseCrm::RecordLink.find_by(**scope, object: "Lead", direction: "outbound")
      linked_ids = [existing&.external_id, user.salesforce_lead_id].compact_blank
      if existing&.converted? || linked_ids.any? { |id| !Associations.matching_id?(id, lead_id) }
        raise LeadConversionReconciliationError,
              "Existing Lead link conflicts with the matching Lead"
      end

      converted_status = status(api)
      raise InvalidApiResponse, "Missing converted Lead status" if converted_status.blank?
      unless OutboundTopicsFlow.current_owner?(
               post.topic_id,
               configuration,
               manual: acting_user.present?,
               create_contact: true,
               convert_lead: true,
             )
        raise Case::ConfigurationUnavailable
      end
      contact_id, reason = convert_and_confirm(api, lead_id, converted_status)
      UserCustomField.transaction do
        DiscourseCrm::RecordLink.mark_converted!(
          **scope,
          object: "Lead",
          external_id: lead_id,
          to_object: "Contact",
          to_id: contact_id,
        )
        DiscourseCrm::RecordLink.link!(
          **scope,
          object: "Contact",
          external_id: contact_id,
          converted_from_id: lead_id,
        )
        user.salesforce_lead_id = nil if user.salesforce_lead_id.present?
        Contact.link!(
          user,
          contact_id,
          created: false,
          acting_user:,
          source_topic_id: post.topic_id,
        )
        DiscourseCrm::SyncAttempt.record(configuration, user.id, reason: reason, post_id: post.id)
      end
      contact_id
    end

    def self.convert_and_confirm(api, id, status)
      [api.convert_lead(id, status), "case_lead_converted"]
    rescue Faraday::Error, InvalidApiResponse => error
      # A timeout or invalid response can follow a successful, irreversible conversion.
      if error.is_a?(InvalidApiResponse) && error.status && error.status < 500 &&
           error.status != 408
        raise
      end
      lead = api.get("sobjects/Lead/#{id}")
      contact_id = lead["ConvertedContactId"]
      unless Associations.matching_id?(lead["Id"], id) && lead["IsConverted"] == true &&
               Associations::ID_PATTERN.match?(contact_id.to_s) && contact_id.start_with?("003")
        raise error
      end
      [contact_id, "case_lead_conversion_confirmed"]
    end
    private_class_method :convert_and_confirm
  end
end
