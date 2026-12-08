# frozen_string_literal: true

module Salesforce
  class SyncAccess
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
