# frozen_string_literal: true

module DiscourseCrm
  class OutboundTopicsFlow
    def self.enabled
      SyncConfiguration.enabled_providers.filter_map do |provider|
        provider.flow("outbound", "topics")
      end
    end

    def self.direction
      "outbound"
    end

    def self.kind
      "topics"
    end

    def self.requires_groups?
      false
    end

    def self.validate_mappings!(configuration)
      raise Discourse::InvalidParameters.new(:mappings) if configuration.mappings.present?
      names = configuration.tag_names
      ids = configuration.category_ids
      if ids.present? && Category.where(id: ids).count != ids.size
        raise Discourse::InvalidParameters.new(:category_ids)
      end
      unless names.size <= 100 && names.all?(&:present?) && (names.present? || ids.present?)
        raise Discourse::InvalidParameters.new(:tag_names)
      end
    end

    def self.configurations
      DiscourseCrm::SyncConfiguration.active.outbound.where(provider: self::PROVIDER, kind: kind)
    end

    def self.matching(names, category_id)
      configurations.order(:id).detect { |config| config.matches_topic_scope?(names, category_id) }
    end

    def self.configuration_job
      Jobs::DiscourseCrm::SyncOutboundTopics
    end

    def self.owned_topics(configuration)
      Topic.listable_topics.where(
        id:
          TopicCustomField.where(
            name: self::CONFIGURATION_FIELD,
            value: configuration.id.to_s,
          ).select(:topic_id),
      )
    end

    def self.retryable_post?(attempt)
      topic = attempt.post.topic
      topic.present? && !topic.private_message? &&
        topic.custom_fields[self::CONFIGURATION_FIELD] == attempt.configuration_id.to_s
    end

    def self.refresh_topics(topics, configuration)
      topics.each do |topic|
        Jobs.enqueue(
          topic_job,
          topic_id: topic.id,
          configuration_id: configuration.id,
          refresh: true,
        )
      end
    end

    def self.retry_post(post, configuration)
      if post.is_first_post?
        Jobs.enqueue(
          topic_job,
          topic_id: post.topic_id,
          configuration_id: configuration.id,
          refresh: true,
        )
      else
        Jobs.enqueue(reply_job, post_id: post.id, configuration_id: configuration.id)
      end
    end

    def self.post_created(post)
      topic = post.topic
      owner = topic.custom_fields[self::CONFIGURATION_FIELD]
      if owner
        if post.is_first_post? || !linked?(topic)
          Jobs.enqueue(topic_job, topic_id: topic.id, configuration_id: owner.to_i)
        else
          Jobs.enqueue(reply_job, post_id: post.id, configuration_id: owner.to_i)
        end
      elsif post.is_first_post? && !linked?(topic) &&
            (configuration = matching(topic.tags.pluck(:name), topic.category_id))
        enroll(topic, configuration)
      else
        return false
      end
      true
    end

    def self.retry_pending_after_save?(_configuration)
      false
    end

    def self.enroll(topic, configuration, refresh: false)
      return unless topic.id && configuration && !topic.private_message?
      Topic.transaction do
        return unless Topic.listable_topics.where(id: topic.id).lock.pick(:id)
        fields =
          TopicCustomField
            .where(topic_id: topic.id, name: [self::ACCOUNT_FIELD, self::CONFIGURATION_FIELD])
            .pluck(:name, :value)
            .to_h
        owner = fields[self::CONFIGURATION_FIELD]
        if fields[self::ACCOUNT_FIELD] && fields[self::ACCOUNT_FIELD] != configuration.account
          return
        end
        if owner != configuration.id.to_s
          return if owner && configurations.exists?(id: owner)
          topic.upsert_custom_fields(
            self::CONFIGURATION_FIELD => configuration.id.to_s,
            self::ACCOUNT_FIELD => configuration.account,
          )
        end
      end
      Jobs.enqueue(
        topic_job,
        topic_id: topic.id,
        configuration_id: configuration.id,
        refresh: refresh,
      )
    end
  end
end
