# frozen_string_literal: true

module Salesforce
  class SyncAccess
    def self.permission_error(
      message,
      api:,
      requirements:,
      guidance: I18n.t("salesforce.access.introduction")
    )
      instance = api.faraday.url_prefix
      user_id = api.integration_user_id
      settings_link =
        if user_id
          address = CGI.escape("/#{user_id}?noredirect=1&isUserEntityOverride=1")
          {
            url: URI.join(instance, "/lightning/setup/ManageUsers/page?address=#{address}").to_s,
            label: I18n.t("salesforce.access.open_integration_user"),
          }
        else
          {
            url: URI.join(instance, "/lightning/setup/PermSets/home").to_s,
            label: I18n.t("salesforce.access.open_permission_sets"),
          }
        end
      DiscourseCrm::PermissionError.new(message, guidance:, requirements:, settings_link:)
    end

    def self.warnings(api, object, metadata, inbound:)
      warnings = []
      operations = inbound ? %w[queryable] : %w[queryable createable updateable]
      operations.each do |operation|
        unless metadata[operation]
          warnings << I18n.t("salesforce.access.#{operation}", object_name: object)
        end
      end

      fields = metadata.fetch("fields").index_by { |field| field.fetch("name") }
      required = %w[Id Email]
      required << "IsDeleted" if inbound || object == "Lead"
      required << RecordImport::MODIFIED_FIELD if inbound
      required << "IsConverted" if object == "Lead"
      required << "ConvertedContactId" if object == "Lead" && !inbound
      missing = required - fields.keys
      if missing.present?
        warnings << I18n.t(
          "salesforce.access.read_fields",
          object_name: object,
          fields: missing.join(", "),
        )
      end
      if fields.dig("Email", "filterable") == false
        warnings << I18n.t("salesforce.access.filter_email", object_name: object)
      end
      unless inbound || fields.dig("Email", "createable")
        warnings << I18n.t("salesforce.access.create_email", object_name: object)
      end
      if !inbound && object == "Lead" && !contact_lookup_available?(api)
        warnings << I18n.t("salesforce.access.contact_lookup")
      end
      warnings
    end

    def self.check_topics!(create_contact:, convert_lead: false)
      api = Api.new
      case_fields = %w[ContactId Subject Description]
      case_fields << "Origin" if SiteSetting.salesforce_case_origin.present?
      warnings =
        object_warnings(
          api,
          "Case",
          operations: %w[queryable createable],
          read: %w[CaseNumber Status],
          create: case_fields,
        )
      if warnings.empty?
        comment_warnings =
          object_warnings(
            api,
            "CaseComment",
            operations: %w[createable],
            create: %w[ParentId CommentBody IsPublished],
          )
        warnings << I18n.t("salesforce.access.case_comments") if comment_warnings.present?
      end
      if create_contact
        create = %w[Email FirstName LastName Description]
        create << "LeadSource" if SiteSetting.salesforce_lead_source.present?
        update = Contact.sync_mode == "link_only" ? [] : Contact.fields_to_sync.map(&:to_s)
        operations = %w[queryable createable]
        operations << "updateable" if update.present? || convert_lead
        warnings.concat(
          object_warnings(api, "Contact", operations:, read: %w[Id Email], create:, update:),
        )
      end
      warnings.concat(lead_conversion_warnings(api)) if create_contact && convert_lead
      return if warnings.empty?
      raise permission_error(
              I18n.t("salesforce.access.topic_permissions"),
              api:,
              requirements: warnings.map { |text| { text: } },
            )
    end

    def self.lead_conversion_warnings(api)
      return [I18n.t("salesforce.access.enable_leads")] unless Salesforce.leads_enabled?
      warnings =
        object_warnings(
          api,
          "Lead",
          operations: %w[queryable updateable],
          read: %w[Id Email IsConverted],
          create: [],
        )
      warnings.concat(
        object_warnings(api, "Account", operations: %w[createable updateable], create: []),
      )
      if object_warnings(api, "Opportunity", operations: %w[createable updateable], create: []).any?
        warnings << I18n.t("salesforce.access.conversion_opportunities")
      end
      permissions = api.query("SELECT PermissionsConvertLeads FROM UserPermissionAccess LIMIT 1")
      unless permissions.fetch("records").first&.fetch("PermissionsConvertLeads")
        warnings << I18n.t("salesforce.access.convert_leads")
      end
      warnings << I18n.t("salesforce.access.converted_status") unless CaseLeadConversion.status(api)
      warnings
    end
    private_class_method :lead_conversion_warnings

    def self.object_warnings(api, object, operations:, create:, read: [], update: [])
      metadata = api.describe(object, refresh: true)
      fields = metadata.fetch("fields").index_by { |field| field.fetch("name") }
      warnings =
        operations.filter_map do |operation|
          I18n.t("salesforce.access.#{operation}", object_name: object) unless metadata[operation]
        end
      {
        read_fields: read - fields.keys,
        create_fields: create.reject { |name| fields.dig(name, "createable") },
        update_fields: update.reject { |name| fields.dig(name, "updateable") },
      }.each do |key, missing|
        if missing.present?
          warnings << I18n.t(
            "salesforce.access.#{key}",
            object_name: object,
            fields: missing.join(", "),
          )
        end
      end
      if %w[Contact Lead].include?(object) && fields.dig("Email", "filterable") == false
        warnings << I18n.t("salesforce.access.filter_email", object_name: object)
      end
      warnings
    rescue InvalidApiResponse => error
      raise unless error.object_unavailable?
      return [I18n.t("salesforce.access.cases_unavailable")] if object == "Case"
      [I18n.t("salesforce.access.topic_object_unavailable", object_name: object)]
    end
    private_class_method :object_warnings

    def self.contact_lookup_available?(api)
      contact = api.describe("Contact", refresh: true)
      fields = contact.fetch("fields").index_by { |field| field.fetch("name") }
      contact["queryable"] && fields.key?("Id") && fields.key?("Email") &&
        fields.dig("Email", "filterable") != false
    rescue InvalidApiResponse => error
      raise unless error.object_unavailable?
      false
    end
    private_class_method :contact_lookup_available?
  end
end
