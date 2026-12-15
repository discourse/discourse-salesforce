# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe "HubSpot topic sync" do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:category)

  before do
    SiteSetting.salesforce_enabled = false
    sign_in(admin)
  end

  it "offers tickets without Salesforce and rechecks permissions when saving" do
    path = "/salesforce/admin/guided-sync/configurations.json"
    settings = {
      provider: "hubspot",
      object: "ticket",
      kind: "topics",
      direction: "outbound",
      name: "Support",
      category_ids: [category.id],
      schedule: "manual",
      mappings: [],
      create_contact: true,
      backfill: true,
    }
    post path, params: { configuration: settings }, as: :json
    expect(response).to have_http_status(:bad_gateway)
    expect(DiscourseCrm::SyncConfiguration.count).to eq(0)
    stub_ticket_pipeline
    stub_request(
      :post,
      "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
    ).to_return(
      body: {
        hubId: 12_345,
        scopes: %w[
          crm.objects.tickets.read
          crm.objects.tickets.write
          crm.objects.contacts.read
          crm.objects.contacts.write
        ],
      }.to_json,
    )
    post path, params: { configuration: settings }, as: :json
    expect(response).to have_http_status(:created)
    saved = response.parsed_body.fetch("configuration")
    expect(saved["create_contact"]).to be(true)
    expect(saved).not_to have_key("convert_lead")
    expect(Jobs::DiscourseCrm::SyncOutboundTopics.jobs.sole["args"].first["reason"]).to eq(
      "backfill",
    )
  end

  it "marks a failure resolved even when the activity filter hides the successful retry" do
    topic = Fabricate(:topic, category:)
    first_post = Fabricate(:post, topic:)
    reply = Fabricate(:post, topic:)
    configuration =
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "12345",
        kind: "topics",
        object: "ticket",
        mappings: [],
        category_ids: [category.id],
      )
    Hubspot::OutboundTopicsFlow.enroll(topic, configuration)
    failure =
      DiscourseCrm::SyncAttempt.record(
        configuration,
        nil,
        post_id: first_post.id,
        error: Hubspot::InvalidApiResponse.new(status: 400),
      )
    DiscourseCrm::SyncAttempt.record(
      configuration,
      nil,
      post_id: reply.id,
      error: Hubspot::InvalidCredentials.new,
    )
    DiscourseCrm::SyncAttempt.record(
      configuration,
      nil,
      post_id: first_post.id,
      reason: "ticket_created",
    )

    get "/salesforce/admin/guided-sync/activity.json", params: { outcome: "failed" }
    pending, resolved = response.parsed_body.fetch("attempts")
    expect(pending["retryable_post"]).to be(true)
    Jobs::Hubspot::PushTopic.clear
    post "/salesforce/admin/guided-sync/activity/#{pending["id"]}/retry.json"
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["errors"]).to eq(
      [I18n.t("discourse_crm.sync_activity.errors.hubspot_note_paused")],
    )
    expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
    expect(resolved).to include("synced_later" => true, "retryable_post" => false)
    post "/salesforce/admin/guided-sync/activity/#{failure.id}/retry.json"
    expect(response).to have_http_status(:bad_request)
  end

  it "only adopts a ticket that links back to the pending post and resumes replies" do
    topic = Fabricate(:topic, category:)
    first_post = Fabricate(:post, topic:)
    configuration =
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "12345",
        kind: "topics",
        object: "ticket",
        mappings: [],
        category_ids: [category.id],
      )
    Hubspot::OutboundTopicsFlow.enroll(topic, configuration)
    first_post.upsert_custom_fields(Hubspot::TicketDelivery::PENDING_FIELD => configuration.account)
    attempt =
      DiscourseCrm::SyncAttempt.record(
        configuration,
        nil,
        post_id: first_post.id,
        error: Hubspot::TicketDelivery::Unconfirmed.new,
      )
    get "/salesforce/admin/guided-sync/activity.json"
    expect(response.parsed_body["attempts"].sole["can_reconcile_ticket_write"]).to be(true)
    expect(DiscourseCrm::SyncAttempt.prunable).to be_empty
    path = "/salesforce/admin/guided-sync/activity/#{attempt.id}/reconcile.json"
    stub_request(:get, hubspot_url("objects/tickets/55")).with(
      query: {
        properties: "content",
      },
    ).to_return(
      { status: 404 },
      { body: { id: "55", properties: { content: "Other post" } }.to_json },
      {
        body: {
          id: "55",
          properties: {
            content: "@author\n#{first_post.full_url}\n\ncontent",
          },
        }.to_json,
      },
    )
    2.times do
      post path, params: { remote_id: "55" }, as: :json
      expect(response).to have_http_status(:conflict)
      expect(attempt.reload.pending_ticket_write).to be_present
    end
    Jobs::Hubspot::PushTopic.clear
    post path, params: { remote_id: "55" }, as: :json
    expect(response).to have_http_status(:ok)
    expect(topic.reload.custom_fields[Hubspot::OutboundTopicsFlow::TICKET_FIELD]).to eq("55")
    expect(attempt.reload.pending_ticket_write).to be_nil
    expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["topic_id"]).to eq(topic.id)
  end

  context "when creating a note times out" do
    fab!(:topic) { Fabricate(:topic, category:) }
    fab!(:first_post) { Fabricate(:post, topic:) }
    fab!(:reply) { Fabricate(:post, topic:) }

    let(:configuration) do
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
    let!(:note) { stub_request(:post, hubspot_url("objects/notes")).to_timeout }
    let(:attempt) { DiscourseCrm::SyncAttempt.sole }
    let(:path) { "/salesforce/admin/guided-sync/activity/#{attempt.id}/reconcile.json" }

    def push_reply
      Jobs::Hubspot::PushTopic.new.execute(post_id: reply.id, configuration_id: configuration.id)
    end

    before do
      Hubspot::OutboundTopicsFlow.enroll(topic, configuration)
      topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
      Jobs::Hubspot::PushTopic.clear
      push_reply
    end

    def stub_remote_note(ticket_id, archived: false)
      stub_request(:get, hubspot_url("objects/notes/12")).with(
        query: {
          properties: "hs_note_body",
          associations: "tickets",
        },
      ).to_return(
        body: {
          id: "12",
          archived: archived,
          properties: {
            hs_note_body: "@author<br>#{reply.full_url}<br>content",
          },
          associations: {
            tickets: {
              results: [{ id: ticket_id }],
            },
          },
        }.to_json,
      )
    end

    it "keeps the note pending when the admin enters a nonexistent ID" do
      stub_request(:get, hubspot_url("objects/notes/99")).with(
        query: {
          properties: "hs_note_body",
          associations: "tickets",
        },
      ).to_return(status: 404)
      post path, params: { remote_id: "99" }, as: :json
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body["errors"]).to eq([I18n.t("hubspot.error.reconcile_conflict")])
      expect(attempt.reload.pending_ticket_write).to be_present
    end

    it "keeps a note pending if the matching record is archived" do
      stub_remote_note("55", archived: true)
      post path, params: { remote_id: "12" }, as: :json
      expect(response).to have_http_status(:conflict)
      expect(attempt.reload.pending_ticket_write).to be_present
      expect(reply.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to be_nil
    end

    it "blocks repeat writes and adopts the matching note without posting it again" do
      push_reply
      expect(note).to have_been_requested.once
      expect(attempt).not_to be_retryable_post
      stub_remote_note("55")
      post path, params: { remote_id: "12" }, as: :json
      expect(response).to have_http_status(:ok)
      expect(reply.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to eq("12")
      expect(attempt.reload.pending_ticket_write).to be_nil
      expect(DiscourseCrm::SyncAttempt.last.reason).to eq("note_adopted")
      push_reply
      expect(note).to have_been_requested.once
    end

    it "clears a pending note without retrying while its ticket is missing" do
      topic.upsert_custom_fields(
        Hubspot::TicketStatus::FIELD => Hubspot::TicketStatus::MISSING_STATUS,
      )
      post path, params: { confirmed_absent: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["message"]).to eq(
        I18n.t("discourse_crm.sync_activity.errors.hubspot_note_paused"),
      )
      expect(attempt.reload.pending_ticket_write).to be_nil
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
    end

    it "clears a pending note without queueing a retry outside the configured categories" do
      topic.update!(category: Fabricate(:category))
      post path, params: { confirmed_absent: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["message"]).to eq(
        I18n.t("discourse_crm.sync_activity.errors.topic_out_of_scope"),
      )
      expect(attempt.reload.pending_ticket_write).to be_nil
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
    end

    it "rejects a note linked to another ticket and retries only after confirming absence" do
      stub_remote_note("56")
      post path, params: { remote_id: "12" }, as: :json
      expect(response).to have_http_status(:conflict)
      expect(Jobs::Hubspot::PushTopic.jobs).to be_empty
      post path, params: { confirmed_absent: true }, as: :json
      expect(response).to have_http_status(:ok)
      expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["post_id"]).to eq(reply.id)
      post path, params: { confirmed_absent: true }, as: :json
      expect(response).to have_http_status(:conflict)
    end
  end
end
