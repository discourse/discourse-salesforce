# frozen_string_literal: true

module Jobs
  class RefreshSalesforceCases < ::Jobs::Base
    def execute(args)
      configuration =
        ::Salesforce::OutboundTopicsFlow.configurations.find_by(id: args[:configuration_id])
      return unless configuration&.reason_enabled?("scheduled")
      records = owned_cases(configuration).where(topic_id: args[:topic_ids]).to_a
      return if records.empty?
      api = ::Salesforce::Api.new
      return if configuration.connection_changed?
      records.each do |record|
        Jobs.enqueue(
          :sync_case_comments,
          topic_id: record.topic_id,
          configuration_id: configuration.id,
        )
      end
      started_at = Time.current
      ids = records.map { |record| CGI.escape(record.uid) }.join(",")
      rows = api.get("composite/sobjects/Case?fields=Id,CaseNumber,Status&ids=#{ids}")
      unless rows.is_a?(Array) && rows.size == records.size
        raise ::Salesforce::InvalidApiResponse, "Unexpected Salesforce Case collection response"
      end
      api.cache_case_stages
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

    def owned_cases(configuration)
      ::Salesforce::Case.where(topic_id: configuration.flow.owned_topics(configuration).select(:id))
    end

    def apply_result(configuration, snapshot, row, started_at)
      ::Salesforce::CaseDelivery.with_topic_lock(snapshot.topic_id) do
        return if configuration.connection_changed?
        unless ::Salesforce::OutboundTopicsFlow.configurations.exists?(
                 id: configuration.id,
                 account: configuration.account,
               )
          return
        end
        record = owned_cases(configuration).find_by(id: snapshot.id, uid: snapshot.uid)
        return unless record
        return if record.last_synced_at && record.last_synced_at >= started_at

        post = record.topic&.first_post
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
