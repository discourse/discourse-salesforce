# frozen_string_literal: true

module Hubspot
  class TicketReconciliation
    class Conflict < StandardError
    end

    def self.available?(attempt)
      return false unless attempt.error_class == TicketDelivery::Unconfirmed.name
      configuration = attempt.configuration
      topic = attempt.post&.topic
      marker = attempt.pending_ticket_write
      configuration&.flow == OutboundTopicsFlow && configuration.active? && SyncProvider.enabled? &&
        !configuration.connection_changed? && topic.present? && !topic.private_message? &&
        topic.custom_fields[OutboundTopicsFlow::CONFIGURATION_FIELD] == configuration.id.to_s &&
        topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD] == configuration.account &&
        marker.present? && marker.value == configuration.account &&
        marker.created_at <= attempt.created_at
    end

    def self.resolve!(attempt, remote_id:, confirmed_absent:)
      raise Conflict unless attempt.post
      TicketDelivery.with_lock(attempt.post.topic_id) do
        raise Conflict unless available?(attempt.reload)
        post = attempt.post
        configuration = attempt.configuration
        if confirmed_absent && remote_id.blank?
          attempt.pending_ticket_write.destroy!
          return OutboundTopicsFlow.retry_post(post, configuration) || :cleared
        end
        raise Conflict if confirmed_absent || !remote_id.to_s.match?(/\A[1-9]\d*\z/)
        verify_record!(post, remote_id, configuration.account)
        PostCustomField.transaction do
          if post.is_first_post?
            raise Conflict if OutboundTopicsFlow.linked?(post.topic)
            post.topic.upsert_custom_fields(OutboundTopicsFlow::TICKET_FIELD => remote_id)
          else
            raise Conflict if post.custom_fields[TicketDelivery::NOTE_FIELD]
            post.upsert_custom_fields(TicketDelivery::NOTE_FIELD => remote_id)
          end
          attempt.pending_ticket_write.destroy!
          reason = post.is_first_post? ? "ticket_adopted" : "note_adopted"
          DiscourseCrm::SyncAttempt.record(configuration, nil, reason:, post_id: post.id)
        end
        OutboundTopicsFlow.retry_post(post, configuration) if post.is_first_post?
      end
    end

    def self.verify_record!(post, id, account)
      api = Api.new
      raise Conflict unless api.account == account
      record =
        if post.is_first_post?
          api.get("objects/tickets/#{id}", properties: "content", allow_not_found: true)
        else
          api.get(
            "objects/notes/#{id}",
            properties: "hs_note_body",
            associations: "tickets",
            allow_not_found: true,
          )
        end
      raise Conflict unless Api.active_record_id(record) == id && SyncProvider.account == account
      properties = record["properties"]
      raise Conflict unless properties.is_a?(Hash)
      if post.is_first_post?
        url = properties["content"].to_s.lines.second
      else
        tickets = record.dig("associations", "tickets", "results")
        ticket_id = post.topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD]
        unless ticket_id.present? && tickets.is_a?(Array) &&
                 tickets.any? { |ticket| ticket.is_a?(Hash) && ticket["id"] == ticket_id }
          raise Conflict
        end
        url = properties["hs_note_body"].to_s.split(%r{<br\s*/?>})[1]
      end
      unless %r{\A#{Regexp.escape(Discourse.base_url)}/t/[^/?#]+/#{post.topic_id}/#{post.post_number}\z}.match?(
               url.to_s.strip,
             )
        raise Conflict
      end
    end
    private_class_method :verify_record!
  end
end
