# frozen_string_literal: true

module Jobs::Hubspot
  class PushTopic < ::Jobs::Base
    sidekiq_options retry: 5

    def execute(args)
      return unless ::Hubspot::SyncProvider.enabled? && ::Hubspot::SyncProvider.credentials?
      topic_id = args[:topic_id] || Post.where(id: args[:post_id]).pick(:topic_id)
      return unless topic_id
      ::Hubspot::TicketDelivery.with_lock(topic_id) do
        configuration =
          ::Hubspot::OutboundTopicsFlow.configurations.find_by(id: args[:configuration_id])
        return unless configuration
        topic = Topic.listable_topics.find_by(id: topic_id)
        return unless topic && ::Hubspot::OutboundTopicsFlow.current_owner?(topic.id, configuration)
        delivery = ::Hubspot::TicketDelivery.new(topic, configuration)
        if args[:from_post_id]
          delivery.push_replies(args[:from_post_id], args[:ticket_id])
        elsif args[:post_id]
          delivery.push_reply(args[:post_id])
        else
          delivery.push_topic(refresh: args[:refresh])
        end
      end
    rescue ::Hubspot::RateLimited => error
      Jobs.enqueue_in(error.retry_after, self.class, args)
    rescue ::Hubspot::TicketDelivery::Unconfirmed, ::DiscourseCrm::PermissionError
      nil
    rescue => error
      raise if ::Hubspot::SyncFailure.retryable?(error)
    end
  end
end
