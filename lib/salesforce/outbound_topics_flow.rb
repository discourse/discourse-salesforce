# frozen_string_literal: true

module Salesforce
  class OutboundTopicsFlow < DiscourseCrm::OutboundTopicsFlow
    PROVIDER = "salesforce"
    CONFIGURATION_FIELD = "salesforce_case_sync_configuration_id"
    ACCOUNT_FIELD = "salesforce_case_sync_account"

    def self.objects
      ["Case"]
    end

    def self.validate_mappings!(configuration)
      super
      SyncAccess.check_topics!(
        create_contact: configuration.create_contact?,
        convert_lead: configuration.convert_lead?,
      )
    end

    def self.topic_job
      Jobs::SyncCase
    end

    def self.reply_job
      Jobs::CreateCaseComment
    end

    def self.linked?(topic)
      topic.has_salesforce_case
    end

    def self.reassignable?(topic)
      return false if Case.exists?(topic_id: topic.id)
      !PostCustomField.exists?(
        post_id: Post.where(topic_id: topic.id, post_number: 1).select(:id),
        name: CaseDelivery::PENDING_FIELD,
      )
    end

    def self.pending_topics(configuration)
      owned_topics(configuration).where.not(id: Case.select(:topic_id))
    end

    def self.refresh_topics(topics, configuration)
      records = Case.where(topic_id: topics.map(&:id)).index_by(&:topic_id)
      super(topics.reject { |topic| records.key?(topic.id) }, configuration)
      if records.present?
        Jobs.enqueue(
          :refresh_salesforce_cases,
          topic_ids: records.keys,
          configuration_id: configuration.id,
        )
      end
    end

    def self.retryable_post?(attempt)
      super && attempt.error_class != CaseDelivery::Unconfirmed.name &&
        attempt.pending_case_write.nil?
    end

    def self.retry_pending_after_save?(configuration)
      configuration.saved_change_to_create_contact?(from: false, to: true) ||
        configuration.saved_change_to_convert_lead?(from: false, to: true)
    end

    def self.resume_for_authors(user_ids)
      return if user_ids.blank? || !SyncProvider.enabled?
      topics = Topic.where(user_id: user_ids).where.not(id: Case.select(:topic_id))
      TopicCustomField
        .where(
          topic_id: topics.select(:id),
          name: CONFIGURATION_FIELD,
          value:
            configurations.where(create_contact: false).select("crm_sync_configurations.id::text"),
        )
        .pluck(:topic_id, :value)
        .each do |topic_id, owner|
          Jobs.enqueue(:sync_case, topic_id: topic_id, configuration_id: owner.to_i)
        end
    end
  end
end
