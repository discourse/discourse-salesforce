# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe "Missing HubSpot tickets" do
  include_context "with hubspot spec helper"

  fab!(:admin)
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
    expect(response.parsed_body.fetch("hubspot_ticket")).to include("id" => "55", "missing" => true)

    stub_ticket
    unlink
    expect(response).to have_http_status(:conflict)
    sync
    expect(response.parsed_body.fetch("ticket")).to include("id" => "55", "missing" => false)
    expect(Jobs::Hubspot::PushTopic.jobs.sole["args"].first["from_post_id"]).to eq(reply.id)
  end
end
