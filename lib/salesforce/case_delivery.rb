# frozen_string_literal: true

module Salesforce
  module CaseDelivery
    class Unconfirmed < StandardError
    end

    PENDING_FIELD = "salesforce_case_write_pending"

    def self.check_account!(topic)
      expected = topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD]
      if expected && expected != SyncProvider.account
        raise Discourse::InvalidParameters.new(:salesforce_instance_url)
      end
    end

    def self.with_topic_lock(topic_id, &block)
      DistributedMutex.synchronize("salesforce_case_topic_#{topic_id}", validity: 5.minutes, &block)
    end

    # The caller holds the topic lock. Persist the marker before the POST so a
    # worker crash between Salesforce accepting it and saving the ID is safe.
    def self.create(post)
      raise Unconfirmed if post.custom_fields[PENDING_FIELD].present?
      post.upsert_custom_fields(PENDING_FIELD => SyncProvider.account.presence || "true")
      begin
        yield
      rescue Salesforce::InvalidApiResponse => error
        raise Unconfirmed unless (400..499).cover?(error.status) && error.status != 408
        clear_pending(post)
        raise
      rescue Faraday::Error, JSON::ParserError, KeyError
        raise Unconfirmed
      end
      clear_pending(post)
    end

    def self.clear_pending(post)
      PostCustomField.where(post_id: post.id, name: PENDING_FIELD).delete_all
      post.custom_fields.delete(PENDING_FIELD)
    end

    def self.track(configuration, post)
      result = yield
      if configuration && %i[skipped_waiting_for_contact skipped_rate_limit].include?(result)
        attempts =
          DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id, post_id: post.id)
        unless attempts.order(id: :desc).pick(:reason) == result.to_s
          DiscourseCrm::SyncAttempt.record(
            configuration,
            nil,
            reason: result.to_s,
            post_id: post.id,
          )
        end
      elsif configuration && result
        DiscourseCrm::SyncAttempt.record(configuration, nil, reason: result.to_s, post_id: post.id)
        if %i[case_created case_refreshed comment_created case_adopted comment_adopted].include?(
             result,
           )
          configuration.update_column(:last_synced_at, Time.current)
        end
      end
      result
    rescue StandardError => error
      if configuration
        DiscourseCrm::SyncAttempt.record(configuration, nil, error: error, post_id: post.id)
      end
      raise
    end
  end
end
