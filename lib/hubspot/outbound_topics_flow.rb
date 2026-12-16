# frozen_string_literal: true

module Hubspot
  class OutboundTopicsFlow < DiscourseCrm::OutboundTopicsFlow
    PROVIDER = "hubspot"
    CONFIGURATION_FIELD = "hubspot_ticket_sync_configuration_id"
    ACCOUNT_FIELD = "hubspot_ticket_sync_account"
    TICKET_FIELD = "hubspot_ticket_id"

    def self.objects
      ["ticket"]
    end

    def self.validate_mappings!(configuration)
      super
      check_access!(create_contact: configuration.create_contact?)
    end

    def self.check_access!(create_contact:)
      api = Api.new(refresh_token_info: true)
      scopes = api.scopes
      raise InvalidApiResponse.new("Invalid HubSpot token scopes") unless scopes.is_a?(Array)
      required = %w[crm.objects.contacts.write]
      if scopes.exclude?("tickets")
        required.concat(%w[crm.objects.tickets.read crm.objects.tickets.write])
      end
      required << "crm.objects.contacts.read" if create_contact
      missing = required - scopes
      if missing.any?
        raise DiscourseCrm::PermissionError.new(
                I18n.t("hubspot.access.ticket_access"),
                guidance: I18n.t("hubspot.access.grant_scopes"),
                requirements: missing.map { |scope| { text: scope, code: true } },
              )
      end
      api.ticket_stage(refresh: true)
    end

    def self.topic_job
      Jobs::Hubspot::PushTopic
    end

    def self.reply_job
      Jobs::Hubspot::PushTopic
    end

    def self.linked?(topic)
      topic.custom_fields[TICKET_FIELD].present?
    end

    def self.reassignable?(topic)
      !linked?(topic.reload) &&
        !topic.first_post&.custom_fields&.key?(TicketDelivery::PENDING_FIELD)
    end

    def self.pending_topics(configuration)
      unlinked(owned_topics(configuration))
    end

    def self.unlinked(topics)
      topics.where.not(id: TopicCustomField.where(name: TICKET_FIELD).select(:topic_id))
    end

    def self.retry_post(post, configuration)
      unless post.is_first_post?
        return unless current_owner?(post.topic_id, configuration)
        topic = post.topic.reload
        return :ticket_missing if !linked?(topic) || TicketStatus.missing?(topic)
      end
      super
    end

    def self.retryable_post?(attempt)
      super && attempt.error_class != TicketDelivery::Unconfirmed.name &&
        !attempt.pending_ticket_write
    end

    def self.retry_pending_after_save?(configuration)
      configuration.saved_change_to_create_contact? && configuration.create_contact?
    end
  end
end
