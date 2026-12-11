# frozen_string_literal: true

module Jobs
  class RefreshSalesforceCases < ::Jobs::Base
    def execute(args)
      configuration =
        ::Salesforce::OutboundTopicsFlow.configurations.find_by(id: args[:configuration_id])
      return unless configuration&.reason_enabled?("scheduled")
      owned = configuration.flow.owned_topics(configuration).where(id: args[:topic_ids])
      records = ::Salesforce::Case.includes(:topic).where(topic_id: owned.select(:id)).to_a
      records =
        records.select do |record|
          topic = record.topic
          topic && !topic.private_message? &&
            topic.custom_fields[::Salesforce::OutboundTopicsFlow::ACCOUNT_FIELD] ==
              configuration.account
        end
      return if records.empty? || configuration.connection_changed?
      records.each do |record|
        Jobs.enqueue(
          :sync_case_comments,
          topic_id: record.topic_id,
          configuration_id: configuration.id,
        )
      end
      started_at = Time.current
      ids = records.map { |record| CGI.escape(record.uid) }.join(",")
      rows =
        ::Salesforce::Api.new.get("composite/sobjects/Case?fields=Id,CaseNumber,Status&ids=#{ids}")
      unless rows.is_a?(Array) && rows.size == records.size
        raise ::Salesforce::InvalidApiResponse, "Unexpected Salesforce Case collection response"
      end
      records
        .zip(rows)
        .each { |snapshot, row| apply_result(configuration, snapshot, row, started_at) }
    rescue ::Salesforce::InvalidApiResponse,
           ::Salesforce::InvalidCredentials,
           Faraday::Error => error
      ::DiscourseCrm::SyncAttempt.record(configuration, nil, error: error) if configuration
      raise
    end

    private

    def apply_result(configuration, snapshot, row, started_at)
      ::Salesforce::CaseDelivery.with_topic_lock(snapshot.topic_id) do
        record = ::Salesforce::Case.find_by(id: snapshot.id, uid: snapshot.uid)
        topic = record&.topic
        unless topic && !topic.private_message? &&
                 topic.salesforce_case_configuration_id == configuration.id.to_s
          return
        end
        unless ::Salesforce::OutboundTopicsFlow.configurations.exists?(
                 id: configuration.id,
                 account: configuration.account,
               )
          return
        end
        if configuration.connection_changed? ||
             topic.custom_fields[::Salesforce::OutboundTopicsFlow::ACCOUNT_FIELD] !=
               configuration.account
          return
        end
        return if record.last_synced_at && record.last_synced_at >= started_at

        post = topic.first_post
        return unless post
        if row.is_a?(Hash) && ::Salesforce::Associations.matching_id?(row["Id"], record.uid) &&
             row["Status"].present? && row["CaseNumber"].present?
          ::Salesforce::CaseDelivery.track(configuration, post) do
            record.apply_status!(row)
            :case_refreshed
          end
        else
          error =
            ::Salesforce::InvalidApiResponse.new(
              "Could not read linked Case",
              status: row.nil? ? 404 : 502,
            )
          ::DiscourseCrm::SyncAttempt.record(configuration, nil, post_id: post.id, error: error)
        end
      end
    end
  end
end
