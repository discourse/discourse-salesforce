# frozen_string_literal: true

module Hubspot
  class TicketsController < ::ApplicationController
    requires_login
    requires_plugin Salesforce::PLUGIN_NAME

    def sync
      with_ticket do |topic|
        owner = topic.custom_fields[OutboundTopicsFlow::CONFIGURATION_FIELD]
        configuration = OutboundTopicsFlow.configurations.find_by(id: owner)
        if configuration && topic.first_post
          delivery = TicketDelivery.new(topic, configuration)
          delivery.refresh_ticket(topic.first_post, refresh_pipeline: true)
          delivery.enqueue_replies if OutboundTopicsFlow.current_owner?(topic.id, configuration)
        else
          TicketStatus.refresh!(topic, api: Api.new, refresh_pipeline: true)
        end
        render json: { ticket: TicketStatus.for_topic(topic) }
      rescue TicketStatus::Missing
        render json: { ticket: TicketStatus.for_topic(topic) }
      end
    end

    def destroy
      with_ticket do |topic|
        id = params.require(:id)
        account = params.require(:account)
        return conflict(:ticket_changed) unless can_unlink?(topic, id, account)

        api = Api.new
        if api.account != account || TicketStatus.fetch_record(api, id)
          return conflict(:ticket_changed)
        end

        topic.with_lock do
          guardian.ensure_can_see!(topic)
          return conflict(:ticket_changed) unless can_unlink?(topic, id, account)
          fields =
            PostCustomField.where(post_id: Post.with_deleted.where(topic_id: topic.id).select(:id))
          return conflict(:pending_note) if fields.exists?(name: TicketDelivery::PENDING_FIELD)

          fields.where(name: TicketDelivery::NOTE_FIELD).delete_all
          TopicCustomField.where(
            topic_id: topic.id,
            name: [OutboundTopicsFlow::TICKET_FIELD, TicketStatus::FIELD],
          ).delete_all
        end
        TicketStatus.notify(topic)
        head :no_content
      end
    end

    private

    def can_unlink?(topic, id, account)
      TicketStatus.linked?(topic) && TicketStatus.missing?(topic) &&
        topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD] == id &&
        topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD] == account
    end

    def conflict(key)
      render json: { errors: [I18n.t("hubspot.error.#{key}")] }, status: :conflict
    end

    def with_ticket
      raise Discourse::InvalidAccess unless guardian.is_admin?
      topic = Topic.listable_topics.find(params.require(:topic_id))
      guardian.ensure_can_see!(topic)
      TicketDelivery.with_lock(topic.id) do
        topic.reload
        guardian.ensure_can_see!(topic)
        raise Discourse::NotFound unless TicketStatus.linked?(topic)
        yield topic
      end
    rescue InvalidCredentials, InvalidApiResponse, Faraday::Error, JSON::ParserError => error
      unless error.is_a?(JSON::ParserError)
        DiscourseCrm::ConnectionError.log(error, operation: "ticket_sync", provider: "hubspot")
      end
      render json: { errors: [I18n.t("hubspot.error.ticket_sync")] }, status: :bad_gateway
    end
  end
end
