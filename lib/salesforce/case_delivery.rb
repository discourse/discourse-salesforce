# frozen_string_literal: true

module Salesforce
  module CaseDelivery
    class Unconfirmed < StandardError
    end

    PENDING_FIELD = "salesforce_case_write_pending"
    WARNING_FIELD = "salesforce_case_write_warning"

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
    def self.create(post, configuration: nil, manual: false)
      raise Unconfirmed if post.custom_fields[PENDING_FIELD].present?
      PostCustomField.transaction do
        if configuration &&
             !OutboundTopicsFlow.current_owner?(post.topic_id, configuration, manual:)
          raise Case::ConfigurationUnavailable
        end
        post.upsert_custom_fields(PENDING_FIELD => SyncProvider.account.presence || "true")
      end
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
      PostCustomField.where(post_id: post.id, name: [PENDING_FIELD, WARNING_FIELD]).delete_all
      post.custom_fields.delete(WARNING_FIELD)
      post.custom_fields.delete(PENDING_FIELD)
    end

    def self.warn_pending_write(post)
      marker_id = PostCustomField.where(post_id: post.id, name: PENDING_FIELD).pick(:id)
      return if !marker_id || post.custom_fields[WARNING_FIELD] == marker_id.to_s

      Rails.logger.warn(
        "Salesforce did not confirm the write for post #{post.id}. Check Salesforce, then run " \
          "bin/rake 'salesforce:reconcile_case_write[#{post.id},REMOTE_ID]' with the matching " \
          "record ID. Use confirmed_absent only after verifying that no record was created.",
      )
      post.upsert_custom_fields(WARNING_FIELD => marker_id.to_s)
    end
    private_class_method :warn_pending_write

    def self.track(configuration, post, creating: false)
      raise Unconfirmed if creating && post.custom_fields[PENDING_FIELD].present?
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
    rescue Unconfirmed => error
      if configuration
        pending_since =
          PostCustomField.where(post_id: post.id, name: PENDING_FIELD).pick(:created_at)
        recorded =
          DiscourseCrm::SyncAttempt.where(
            configuration_id: configuration.id,
            post_id: post.id,
            error_class: Unconfirmed.name,
            created_at: pending_since..,
          ).exists?
        unless recorded
          DiscourseCrm::SyncAttempt.record(configuration, nil, error:, post_id: post.id)
        end
      else
        warn_pending_write(post)
      end
      raise
    rescue StandardError => error
      if configuration
        DiscourseCrm::SyncAttempt.record(configuration, nil, error: error, post_id: post.id)
      end
      raise
    end
  end
end
