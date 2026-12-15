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
      unlinked(owned_topics(configuration))
    end

    def self.refresh_topics(topic_ids, configuration)
      linked_ids = Case.where(topic_id: topic_ids).distinct.pluck(:topic_id)
      super(topic_ids - linked_ids, configuration)
      if linked_ids.present?
        Jobs.enqueue(
          :refresh_salesforce_cases,
          topic_ids: linked_ids,
          configuration_id: configuration.id,
        )
      end
    end

    def self.retryable_post?(attempt)
      super && attempt.error_class != CaseDelivery::Unconfirmed.name &&
        attempt.pending_case_write.nil?
    end

    def self.retry_pending_after_save?(configuration)
      (configuration.saved_change_to_create_contact? && configuration.create_contact?) ||
        (configuration.saved_change_to_convert_lead? && configuration.convert_lead?)
    end

    def self.unlinked(topics)
      topics.where.not(id: Case.select(:topic_id))
    end
  end
end
