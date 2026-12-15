# frozen_string_literal: true

module Jobs::DiscourseCrm
  class SyncOutboundTopics < ::Jobs::Base
    def execute(args)
      configuration =
        ::DiscourseCrm::SyncConfiguration
          .active
          .outbound
          .where(kind: "topics")
          .find_by(id: args[:configuration_id])
      return unless configuration&.reason_enabled?(args[:reason])

      flow = configuration.flow
      topics =
        case args[:reason]
        when "backfill"
          ::DiscourseCrm::SyncConfiguration.topics_matching_scope(
            configuration.tag_ids,
            configuration.category_ids,
          ).preload(:tags)
        when "retry"
          flow.pending_topics(configuration)
        else
          flow.owned_topics(configuration)
        end
      batch_size = ::DiscourseCrm::ConfigurationScheduler::BATCH_SIZE
      page = topics.where("topics.id > ?", args[:after_topic_id].to_i).order(:id).limit(batch_size)
      if args[:reason] == "backfill"
        candidates = flow.configurations.order(:id).to_a
        topic_ids = page.map(&:id)
        page.each do |topic|
          match = flow.matching(topic.tag_ids, topic.category_id, candidates:)
          next unless match == configuration
          flow.enroll(topic, configuration, refresh: true)
        end
      else
        topic_ids = page.pluck(:id)
        flow.refresh_topics(topic_ids, configuration)
      end
      if topic_ids.size == batch_size
        Jobs.enqueue(
          flow.configuration_job,
          configuration_id: configuration.id,
          reason: args[:reason],
          after_topic_id: topic_ids.last,
        )
      end
    end
  end
end
