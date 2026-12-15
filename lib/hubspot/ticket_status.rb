# frozen_string_literal: true

module Hubspot
  class TicketStatus
    class Missing < InvalidApiResponse
      def initialize
        super("HubSpot ticket unavailable", status: 404)
      end
    end

    MISSING_STATUS = { missing: true }.to_json
    FIELD = "hubspot_ticket_status"

    def self.linked?(topic)
      SyncProvider.enabled? && !topic.private_message? && OutboundTopicsFlow.linked?(topic) &&
        topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD] == SyncProvider.account
    end

    def self.missing?(topic)
      topic.custom_fields[FIELD] == MISSING_STATUS
    end

    def self.for_topic(topic)
      id = topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD]
      account = topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD]
      status = JSON.parse(topic.custom_fields[FIELD] || "{}")
      {
        id: id,
        account: account,
        missing: missing?(topic),
        url: SyncProvider.ticket_url(account, id),
        stages: status["stages"],
        stage_id: status["stage_id"],
      }
    end

    def self.snapshot(pipelines, properties)
      pipeline = pipelines.find { |item| item["id"] == properties["hs_pipeline"] }
      stages = pipeline&.fetch("stages", [])&.sort_by { |stage| stage["displayOrder"] }
      stage_id = properties["hs_pipeline_stage"]
      unless stages&.any? { |stage| stage["id"] == stage_id }
        return yield if block_given?
        raise InvalidApiResponse.new("Unknown HubSpot ticket stage")
      end
      { stage_id:, stages: stages.map { |stage| stage.slice("id", "label") } }.to_json
    end

    def self.fetch_record(api, id)
      record =
        api.get(
          "objects/tickets/#{ERB::Util.url_encode(id)}",
          properties: "hs_pipeline,hs_pipeline_stage",
        )
      return if record.is_a?(Hash) && record["id"] == id && record["archived"] == true
      unless record.is_a?(Hash) && record["id"] == id && record["properties"].is_a?(Hash)
        raise InvalidApiResponse.new("Invalid HubSpot ticket response")
      end
      record
    rescue InvalidApiResponse => error
      raise unless error.status == 404
      nil
    end

    def self.refresh!(topic, api:, refresh_pipeline: false)
      id = topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD]
      raise Discourse::NotFound unless linked?(topic) && api.account == SyncProvider.account
      record = fetch_record(api, id)
      unless record
        save_status(topic, id, MISSING_STATUS)
        raise Missing
      end
      properties = record.fetch("properties")
      status =
        if refresh_pipeline
          snapshot(api.ticket_pipelines(refresh: true), properties)
        else
          snapshot(
            api.ticket_pipelines,
            properties,
          ) { snapshot(api.ticket_pipelines(refresh: true), properties) }
        end
      save_status(topic, id, status)
    end

    def self.save_status(topic, id, status)
      unless linked?(topic.reload) && topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD] == id
        raise Discourse::NotFound
      end
      if topic.custom_fields[FIELD] != status
        topic.upsert_custom_fields(FIELD => status)
        notify(topic)
      end
    end
    private_class_method :save_status

    def self.notify(topic)
      MessageBus.publish(
        "/topic/#{topic.id}",
        { reload_topic: true },
        group_ids: [Group::AUTO_GROUPS[:staff]],
      )
    end
  end
end
