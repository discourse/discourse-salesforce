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
            configuration.tag_names,
            configuration.category_ids,
          )
        when "retry"
          flow.pending_topics(configuration)
        else
          flow.owned_topics(configuration)
        end
      batch_size = ::DiscourseCrm::ConfigurationScheduler::BATCH_SIZE
      page =
        topics.where("topics.id > ?", args[:after_topic_id].to_i).order(:id).limit(batch_size).to_a
      if args[:reason] == "backfill"
        page.each do |topic|
          next unless flow.matching(topic.tags.pluck(:name), topic.category_id) == configuration
          flow.enroll(topic, configuration, refresh: true)
        end
      else
        flow.refresh_topics(page, configuration)
      end
      if page.size == batch_size
        Jobs.enqueue(
          flow.configuration_job,
          configuration_id: configuration.id,
          reason: args[:reason],
          after_topic_id: page.last.id,
        )
      end
    end
  end
end
