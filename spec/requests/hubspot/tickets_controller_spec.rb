# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe Hubspot::TicketsController do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:moderator)
  fab!(:category)
  fab!(:topic) { Fabricate(:topic, category:) }
  fab!(:first_post) { Fabricate(:post, topic:) }
  fab!(:reply) { Fabricate(:post, topic:) }

  let!(:configuration) do
    Fabricate(
      :sync_configuration,
      provider: "hubspot",
      account: "12345",
      kind: "topics",
      object: "ticket",
      mappings: [],
      category_ids: [category.id],
    )
  end

  before do
    SiteSetting.salesforce_enabled = false
    Hubspot::OutboundTopicsFlow.enroll(topic, configuration)
    topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
    Jobs::Hubspot::PushTopic.clear
    stub_ticket_pipeline
  end

  def stub_ticket(stage: "9")
    stub_request(:get, hubspot_url("objects/tickets/55")).with(
      query: {
        properties: "hs_pipeline,hs_pipeline_stage",
      },
    ).to_return(
      body: { id: "55", properties: { hs_pipeline: "7", hs_pipeline_stage: stage } }.to_json,
    )
  end

  def sync
    post "/salesforce/hubspot/tickets/sync.json", params: { topic_id: topic.id }
  end

  describe "#sync" do
    it "refreshes an existing ticket and queues missing replies without creating another ticket" do
      sign_in(admin)
      lookup = stub_ticket
      sync
      expect(response).to have_http_status(:ok)
      ticket = response.parsed_body.fetch("ticket")
      expect(ticket).to include(
        "id" => "55",
        "stage_id" => "9",
        "url" => "https://app.hubspot.com/contacts/12345/record/0-5/55",
      )
      expect(ticket.fetch("stages").pluck("label")).to eq(%w[New Closed])
      expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["from_post_id"]).to eq(reply.id)

      sign_in(moderator)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body.fetch("hubspot_ticket")).to eq(ticket)
      expect(lookup).to have_been_requested.once
      sync
      expect(response).to have_http_status(:forbidden)

      sign_in(topic.user)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body).not_to have_key("hubspot_ticket")
      sync
      expect(response).to have_http_status(:forbidden)
    end

    it "rejects unlinked topics, disabled sync and a different portal" do
      sign_in(admin)
      post "/salesforce/hubspot/tickets/sync.json", params: { topic_id: Fabricate(:topic).id }
      expect(response).to have_http_status(:not_found)
      SiteSetting.hubspot_portal_id = "999"
      sync
      expect(response).to have_http_status(:not_found)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body.fetch("hubspot_ticket")).to be_nil
      SiteSetting.hubspot_portal_id = "12345"
      SiteSetting.enable_guided_sync_configuration = false
      sync
      expect(response).to have_http_status(:not_found)
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
    end

    it "refreshes cached pipelines once when a scheduled sync finds a new stage" do
      Hubspot::Api.new.ticket_pipelines
      stub_ticket(stage: "23")
      pipelines =
        stub_request(:get, hubspot_url("pipelines/tickets")).to_return(
          body: {
            results: [
              {
                id: "7",
                displayOrder: 0,
                stages: [{ id: "23", label: "Testing", displayOrder: 1 }],
              },
            ],
          }.to_json,
        )

      Jobs::Hubspot::PushTopic.new.execute(
        topic_id: topic.id,
        configuration_id: configuration.id,
        refresh: true,
      )

      expect(pipelines).to have_been_requested.twice
      expect(Hubspot::TicketStatus.for_topic(topic.reload)).to include(stage_id: "23")
      expect(DiscourseCrm::SyncAttempt.sole.reason).to eq("ticket_refreshed")
    end

    it "preserves the scheduled status when a manual refresh fails" do
      sign_in(admin)
      stub_ticket(stage: "12")
      Jobs::Hubspot::PushTopic.new.execute(
        topic_id: topic.id,
        configuration_id: configuration.id,
        refresh: true,
      )
      expect(DiscourseCrm::SyncAttempt.sole.reason).to eq("ticket_refreshed")
      stub_ticket(stage: "missing")
      sync
      expect(response).to have_http_status(:bad_gateway)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body.dig("hubspot_ticket", "stage_id")).to eq("12")
    end
  end

  describe "missing tickets" do
    before do
      sign_in(admin)
      stub_request(:get, hubspot_url("objects/tickets/55")).with(
        query: {
          properties: "hs_pipeline,hs_pipeline_stage",
        },
      ).to_return(status: 404)
    end

    def unlink(id: "55", account: "12345")
      delete "/salesforce/hubspot/tickets/#{id}.json", params: { topic_id: topic.id, account: }
    end

    it "records one failure per missing period and keeps checking for restoration" do
      args = { topic_id: topic.id, configuration_id: configuration.id, refresh: true }
      2.times { Jobs::Hubspot::PushTopic.new.execute(args) }
      expect(DiscourseCrm::SyncAttempt.sole.error_class).to eq("Hubspot::TicketStatus::Missing")
      stub_ticket
      Jobs::Hubspot::PushTopic.new.execute(args)
      expect(DiscourseCrm::SyncAttempt.order(:id).pluck(:reason)).to eq(%w[failed ticket_refreshed])
    end

    it "resolves the activity failure when an admin restores the ticket manually" do
      2.times { sync }
      expect(DiscourseCrm::SyncAttempt.sole.error_class).to eq("Hubspot::TicketStatus::Missing")

      stub_ticket
      sync
      expect(response).to have_http_status(:ok)
      get "/salesforce/admin/guided-sync/activity.json", params: { outcome: "failed" }
      expect(response.parsed_body.fetch("attempts").sole).to include(
        "synced_later" => true,
        "retryable_post" => false,
      )
    end

    it "pauses delivery after a scheduled 404 and resumes when the ticket returns" do
      Jobs::Hubspot::PushTopic.new.execute(
        topic_id: topic.id,
        configuration_id: configuration.id,
        refresh: true,
      )
      expect(DiscourseCrm::FailureReason.for(DiscourseCrm::SyncAttempt.sole)).to eq(
        I18n.t("discourse_crm.sync_activity.errors.hubspot_ticket_missing"),
      )
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
      Jobs::Hubspot::PushTopic.new.execute(post_id: reply.id, configuration_id: configuration.id)
      expect(DiscourseCrm::SyncAttempt.count).to eq(1)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body.fetch("hubspot_ticket")).to include(
        "id" => "55",
        "missing" => true,
      )

      stub_ticket
      unlink
      expect(response).to have_http_status(:conflict)
      sync
      expect(response.parsed_body.fetch("ticket")).to include("id" => "55", "missing" => false)
      expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["from_post_id"]).to eq(reply.id)
    end

    it "only removes local links after an admin confirms the missing ticket" do
      reply.upsert_custom_fields(Hubspot::TicketDelivery::NOTE_FIELD => "67", "unrelated" => "keep")
      unlink
      expect(response).to have_http_status(:conflict)
      sync
      expect(response.parsed_body.dig("ticket", "missing")).to be(true)
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
      sign_in(moderator)
      unlink
      expect(response).to have_http_status(:forbidden)
      sign_in(admin)
      unlink(id: "56")
      expect(response).to have_http_status(:conflict)
      unlink(account: "999")
      expect(response).to have_http_status(:conflict)
      unlink
      expect(response).to have_http_status(:no_content)
      get "/t/#{topic.id}.json"
      expect(response.parsed_body.fetch("hubspot_ticket")).to be_nil
      expect(Hubspot::OutboundTopicsFlow.linked?(topic.reload)).to be(false)
      expect(topic.custom_fields[Hubspot::TicketStatus::FIELD]).to be_nil
      expect(reply.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to be_nil
      expect(reply.custom_fields["unrelated"]).to eq("keep")
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty

      DiscourseCrm::RecordLink.link!(
        provider: "hubspot",
        account: "12345",
        object: "contact",
        user_id: topic.user_id,
        external_id: "42",
      )
      stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "56" }.to_json)
      Jobs::Hubspot::PushTopic.new.execute(topic_id: topic.id, configuration_id: configuration.id)
      expect(topic.reload.custom_fields[Hubspot::OutboundTopicsFlow::TICKET_FIELD]).to eq("56")
      expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["from_post_id"]).to eq(reply.id)
    end

    it "blocks unlinking until pending writes are resolved" do
      sync
      reply.upsert_custom_fields(Hubspot::TicketDelivery::PENDING_FIELD => configuration.account)
      unlink
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body["errors"]).to eq([I18n.t("hubspot.error.pending_note")])
      expect(Hubspot::OutboundTopicsFlow.linked?(topic.reload)).to be(true)
    end

    it "keeps the ticket and note links if the second check fails" do
      reply.upsert_custom_fields(Hubspot::TicketDelivery::NOTE_FIELD => "67")
      sync
      stub_request(:get, hubspot_url("objects/tickets/55")).with(
        query: {
          properties: "hs_pipeline,hs_pipeline_stage",
        },
      ).to_return(status: 503)
      unlink
      expect(response).to have_http_status(:bad_gateway)
      expect(Hubspot::OutboundTopicsFlow.linked?(topic.reload)).to be(true)
      expect(reply.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to eq("67")
    end
  end
end
