# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe Jobs::Hubspot::PushTopic do
  include_context "with hubspot spec helper"

  fab!(:category)
  fab!(:topic) { Fabricate(:topic, category:) }
  fab!(:first_post) { Fabricate(:post, topic:, user: topic.user) }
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
      schedule: "manual",
    )
  end

  before do
    SiteSetting.salesforce_enabled = false
    stub_ticket_pipeline
    Jobs::DiscourseCrm::SyncOutboundTopics.new.execute(
      configuration_id: configuration.id,
      reason: "backfill",
    )
  end

  def push
    described_class.new.execute(topic_id: topic.id, configuration_id: configuration.id)
  end

  def link_contact
    DiscourseCrm::RecordLink.link!(
      provider: "hubspot",
      account: "12345",
      object: "contact",
      user_id: topic.user_id,
      external_id: "42",
    )
  end

  def stub_missing_contact(archived:)
    topic.user.email_tokens.delete_all
    link_contact
    stub_request(
      :post,
      "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
    ).to_return(
      body: {
        hubId: 12_345,
        scopes: %w[crm.objects.contacts.read crm.objects.contacts.write tickets],
      }.to_json,
    )
    stub_request(:get, hubspot_url("objects/contacts/42")).to_return(status: 404)
    stub_request(:get, hubspot_url("objects/contacts/42")).with(
      query: {
        archived: true,
      },
    ).to_return(archived ? { body: { id: "42", archived: true }.to_json } : { status: 404 })
  end

  it "replaces an archived contact before sending the ticket even when an import still links it" do
    configuration.update!(create_contact: true)
    stub_missing_contact(archived: true)
    DiscourseCrm::RecordLink.sole.dup.update!(direction: "inbound")
    user_sync =
      Fabricate(:sync_configuration, provider: "hubspot", account: "12345", object: "contact")
    DiscourseCrm::SyncState.store(user_sync.id, topic.user_id, fingerprint: "old")
    stub_request(
      :get,
      hubspot_url("objects/contacts/#{ERB::Util.url_encode(topic.user.email)}"),
    ).with(query: { idProperty: "email" }).to_return(body: { id: "43" }.to_json)
    ticket =
      stub_request(:post, hubspot_url("objects/tickets"))
        .with { |request| JSON.parse(request.body).dig("associations", 0, "to", "id") == "43" }
        .to_return(body: { id: "55" }.to_json)

    push

    expect(ticket).to have_been_requested.once
    expect(user_sync.record_link_for(topic.user_id).external_id).to eq("43")
    expect(user_sync.sync_states.sole.fingerprint).to be_nil
    expect(DiscourseCrm::RecordLink.find_by!(direction: "inbound").external_id).to eq("42")
  end

  it "creates a replacement when HubSpot confirms the archive and finds no email match" do
    configuration.update!(create_contact: true)
    stub_missing_contact(archived: true)
    stub_request(
      :get,
      hubspot_url("objects/contacts/#{ERB::Util.url_encode(topic.user.email)}"),
    ).with(query: { idProperty: "email" }).to_return(status: 404)
    stub_request(:post, hubspot_url("objects/contacts")).with(
      body: {
        properties: {
          email: topic.user.email,
        },
      },
    ).to_return(body: { id: "43" }.to_json)
    stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "55" }.to_json)
    push
    expect(DiscourseCrm::RecordLink.sole.external_id).to eq("43")
    expect(DiscourseCrm::SyncAttempt.sole.reason).to eq("ticket_created")
  end

  it "explains a rejected ticket without suggesting user field mappings" do
    link_contact
    stub_request(:post, hubspot_url("objects/tickets")).to_return(
      status: 400,
      body: { category: "BAD_REQUEST" }.to_json,
    )
    push
    expect(DiscourseCrm::FailureReason.for(DiscourseCrm::SyncAttempt.sole)).to eq(
      I18n.t("discourse_crm.sync_activity.errors.hubspot_ticket_rejected"),
    )
  end

  it "explains generic ticket validation failures and keeps specific provider errors" do
    link_contact
    stub_request(:post, hubspot_url("objects/tickets")).to_return(
      { status: 400, body: { category: "VALIDATION_ERROR" }.to_json },
      {
        status: 400,
        body: { category: "VALIDATION_ERROR", errors: [{ code: "INVALID_EMAIL" }] }.to_json,
      },
    )

    push
    expect(DiscourseCrm::FailureReason.for(DiscourseCrm::SyncAttempt.last)).to eq(
      I18n.t("discourse_crm.sync_activity.errors.hubspot_ticket_rejected"),
    )
    push
    expect(DiscourseCrm::FailureReason.for(DiscourseCrm::SyncAttempt.last)).to eq(
      I18n.t("discourse_crm.sync_activity.errors.invalid_email"),
    )
  end

  it "reports an unavailable linked contact without creating a replacement unless opted in" do
    stub_missing_contact(archived: true)
    push
    expect(DiscourseCrm::SyncAttempt.sole.error_class).to eq("Hubspot::MissingContact")
    expect(DiscourseCrm::RecordLink.sole.external_id).to eq("42")
  end

  it "does not recreate a missing contact without confirmation that it was archived" do
    configuration.update!(create_contact: true)
    stub_missing_contact(archived: false)
    stub_request(
      :get,
      hubspot_url("objects/contacts/#{ERB::Util.url_encode(topic.user.email)}"),
    ).with(query: { idProperty: "email" }).to_return(status: 404)
    push
    expect(DiscourseCrm::SyncAttempt.sole.error_class).to eq("Hubspot::MissingContact")
    expect(DiscourseCrm::RecordLink.sole.external_id).to eq("42")
  end

  it "queues new topics and replies when only HubSpot is enabled" do
    described_class.clear
    other = Fabricate(:topic, category:)
    post = Fabricate(:post, topic: other)
    DiscourseEvent.trigger(:post_created, post, {})
    expect(described_class.jobs.sole["args"].first).to include(
      "topic_id" => other.id,
      "configuration_id" => configuration.id,
    )
    described_class.clear
    other.reload.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
    response = Fabricate(:post, topic: other)
    DiscourseEvent.trigger(:post_created, response, {})
    expect(described_class.jobs.sole["args"].first).to include(
      "post_id" => response.id,
      "configuration_id" => configuration.id,
    )
  end

  it "creates only one ticket when two workers push the same topic concurrently" do
    link_contact
    ticket =
      stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "55" }.to_json)
    args = { topic_id: topic.id, configuration_id: configuration.id }
    barrier = Concurrent::CyclicBarrier.new(2)
    workers =
      2.times.map do
        Thread.new do
          barrier.wait(5)
          described_class.new.execute(args)
        end
      end
    workers.each(&:value)
    expect(ticket).to have_been_requested.once
    expect(topic.reload.custom_fields[Hubspot::OutboundTopicsFlow::TICKET_FIELD]).to eq("55")
  end

  it "does not create a second ticket if another worker links one during the lookup" do
    link_contact
    stub_request(:get, hubspot_url("pipelines/tickets")).to_return do
      topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "77")
      stage = { id: "12", label: "New", displayOrder: 1, metadata: { ticketState: "OPEN" } }
      { body: { results: [{ id: "7", displayOrder: 0, stages: [stage] }] }.to_json }
    end
    ticket =
      stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "88" }.to_json)

    push

    expect(ticket).not_to have_been_requested
    expect(topic.reload.custom_fields[Hubspot::OutboundTopicsFlow::TICKET_FIELD]).to eq("77")
    expect(DiscourseCrm::SyncAttempt.count).to eq(0)
  end

  it "preserves a pending note if another worker starts it during token verification" do
    topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
    stub_request(
      :post,
      "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
    ).to_return do
      reply.upsert_custom_fields(Hubspot::TicketDelivery::PENDING_FIELD => configuration.account)
      { body: { hubId: 12_345, appId: 6789 }.to_json }
    end
    note = stub_request(:post, hubspot_url("objects/notes")).to_return(body: { id: "88" }.to_json)

    described_class.new.execute(post_id: reply.id, configuration_id: configuration.id)

    expect(note).not_to have_been_requested
    expect(reply.reload.custom_fields[Hubspot::TicketDelivery::PENDING_FIELD]).to eq(
      configuration.account,
    )
  end

  it "requeues a rate-limited write without leaving it pending" do
    link_contact
    described_class.clear
    stub_request(:post, hubspot_url("objects/tickets")).to_return(
      status: 429,
      headers: {
        "Retry-After" => "15",
      },
    )
    push
    expect(first_post.reload.custom_fields[Hubspot::TicketDelivery::PENDING_FIELD]).to be_nil
    expect(described_class.jobs.sole["args"].first["topic_id"]).to eq(topic.id)
    expect(DiscourseCrm::SyncAttempt.last.error_class).to eq("Hubspot::RateLimited")
  end

  it "waits for a linked contact, then delivers the ticket and regular replies once" do
    Fabricate(:post, topic:, post_type: Post.types[:whisper])
    Fabricate(:post, topic:, hidden: true)
    2.times { push }
    expect(DiscourseCrm::SyncAttempt.sole.reason).to eq("skipped_waiting_for_hubspot_contact")
    described_class.clear
    user_sync =
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "12345",
        object: "contact",
        mappings: [],
      )
    Hubspot::ConfiguredUserSync.new(user_sync, topic.user).save_link("42")
    expect(described_class.jobs.sole["args"].first["topic_id"]).to eq(topic.id)
    described_class.clear
    ticket =
      stub_request(:post, hubspot_url("objects/tickets")).with(
        body: {
          properties: {
            subject: topic.title,
            content: /#{Regexp.escape(first_post.full_url)}/,
            hs_pipeline: "7",
            hs_pipeline_stage: "12",
          },
          associations: [
            {
              to: {
                id: "42",
              },
              types: [{ associationCategory: "HUBSPOT_DEFINED", associationTypeId: 16 }],
            },
          ],
        },
      ).to_return(body: { id: "55" }.to_json)
    note =
      stub_request(:post, hubspot_url("objects/notes")).with(
        body: {
          properties: {
            hs_timestamp: reply.created_at.iso8601(3),
            hs_note_body: /#{Regexp.escape(reply.full_url)}/,
          },
          associations: [
            {
              to: {
                id: "55",
              },
              types: [{ associationCategory: "HUBSPOT_DEFINED", associationTypeId: 228 }],
            },
          ],
        },
      ).to_return(body: { id: "67" }.to_json)
    push
    args = described_class.jobs.sole["args"].first.symbolize_keys
    expect(args[:from_post_id]).to eq(reply.id)
    2.times { described_class.new.execute(args) }
    push
    expect(ticket).to have_been_requested.once
    expect(Hubspot::TicketStatus.for_topic(topic.reload)).to include(id: "55", stage_id: "12")
    expect(note).to have_been_requested.once
    expect(DiscourseCrm::SyncAttempt.order(:id).pluck(:reason)).to eq(
      %w[skipped_waiting_for_hubspot_contact ticket_created note_created],
    )
  end

  context "when backfilling replies" do
    before do
      topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
      described_class.clear
    end

    def enqueue_replies
      Hubspot::TicketDelivery.new(topic, configuration).enqueue_replies
    end

    def run_batch
      args = described_class.jobs.sole.fetch("args").first.symbolize_keys
      described_class.clear
      described_class.new.execute(args)
    end

    it "queues only one continuation and skips replies sent by a live job" do
      size = Hubspot::TicketDelivery::REPLY_BATCH_SIZE
      reply.upsert_custom_fields(Hubspot::TicketDelivery::NOTE_FIELD => "66")
      Fabricate.times(2, :post, topic: Fabricate(:topic))
      posts = Fabricate.times(size + 3, :post, topic:)
      posts.first.upsert_custom_fields("unrelated_field" => "1")
      note = stub_request(:post, hubspot_url("objects/notes")).to_return(body: { id: "67" }.to_json)
      enqueue_replies
      expect(described_class.jobs.sole["args"].first["from_post_id"]).to eq(posts.first.id)
      described_class.new.execute(post_id: posts.second.id, configuration_id: configuration.id)
      run_batch
      expect(note).to have_been_requested.times(size + 1)
      expect(described_class.jobs.sole["args"].first["from_post_id"]).to eq(posts[-2].id)
      run_batch
      expect(described_class.jobs).to be_empty
      expect(note).to have_been_requested.times(posts.size)
      expect(DiscourseCrm::SyncAttempt.pluck(:post_id)).to match_array(posts.map(&:id))
    end

    it "resumes at the rate-limited reply without retrying earlier rejections" do
      second = Fabricate(:post, topic:)
      third = Fabricate(:post, topic:)
      note =
        stub_request(:post, hubspot_url("objects/notes")).to_return(
          { status: 400 },
          { status: 429, headers: { "Retry-After" => "15" } },
          { body: { id: "68" }.to_json },
          { body: { id: "69" }.to_json },
        )
      enqueue_replies
      run_batch
      expect(note).to have_been_requested.twice
      job = described_class.jobs.sole
      expect(job["args"].first["from_post_id"]).to eq(second.id)
      expect(job["at"]).to be_within(2).of(15.seconds.from_now.to_f)
      expect(second.reload.custom_fields[Hubspot::TicketDelivery::PENDING_FIELD]).to be_nil
      Discourse.redis.without_namespace.del("hubspot_api:12345:6789:cooldown")
      run_batch
      expect(note).to have_been_requested.times(4)
      expect(second.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to eq("68")
      expect(third.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to eq("69")
      expect(described_class.jobs).to be_empty
    end

    it "keeps an uncertain write pending and continues with later replies" do
      later = Fabricate(:post, topic:)
      note =
        stub_request(:post, hubspot_url("objects/notes")).to_timeout.then.to_return(
          body: { id: "68" }.to_json,
        )
      enqueue_replies
      run_batch
      expect(reply.reload.custom_fields[Hubspot::TicketDelivery::PENDING_FIELD]).to eq(
        configuration.account,
      )
      expect(later.reload.custom_fields[Hubspot::TicketDelivery::NOTE_FIELD]).to eq("68")
      enqueue_replies
      run_batch
      expect(note).to have_been_requested.twice
      expect(DiscourseCrm::SyncAttempt.count).to eq(2)
    end

    it "stops if the ticket changes while the batch is queued" do
      enqueue_replies
      topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "56")
      run_batch
      expect(DiscourseCrm::SyncAttempt.count).to eq(0)
      expect(described_class.jobs).to be_empty
    end
  end

  it "sends a retained reply with an unknown author and preserves the post link" do
    topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
    reply.update_columns(user_id: nil, raw: "Still here")
    note =
      stub_request(:post, hubspot_url("objects/notes"))
        .with do |request|
          JSON.parse(request.body).dig("properties", "hs_note_body") ==
            "Unknown author<br>#{reply.full_url}<br><br>Still here"
        end
        .to_return(body: { id: "67" }.to_json)

    described_class.new.execute(post_id: reply.id, configuration_id: configuration.id)

    expect(note).to have_been_requested.once
    expect(DiscourseCrm::SyncAttempt.sole.reason).to eq("note_created")
  end

  { "an entity" => "&", "a line break" => "\n" }.each do |part, character|
    it "limits expanded note HTML without splitting #{part}" do
      topic.upsert_custom_fields(Hubspot::OutboundTopicsFlow::TICKET_FIELD => "55")
      header = "@#{reply.user.username}<br>#{reply.full_url}<br><br>"
      prefix = header + "&amp;" * 13_000
      padding = "x" * (65_536 - 3 - prefix.length - 2)
      reply.update_columns(raw: "&" * 13_000 + padding + character * 100)
      html = nil
      stub_request(:post, hubspot_url("objects/notes")).to_return do |request|
        html = JSON.parse(request.body).dig("properties", "hs_note_body")
        { body: { id: "67" }.to_json }
      end

      described_class.new.execute(post_id: reply.id, configuration_id: configuration.id)

      expect(html.length).to be <= 65_536
      expect(html).to eq(prefix + padding + "...")
    end
  end

  it "only finds or creates a contact after email verification and explicit opt-in" do
    configuration.update!(create_contact: true)
    user = topic.user
    user.email_tokens.delete_all
    token = Fabricate(:email_token, user:)
    push
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_email")
    token.update!(confirmed: true)
    stub_request(:get, hubspot_url("objects/contacts/#{ERB::Util.url_encode(user.email)}")).with(
      query: {
        idProperty: "email",
      },
    ).to_return(status: 404)
    stub_request(:post, hubspot_url("objects/contacts")).with(
      body: {
        properties: {
          email: user.email,
        },
      },
    ).to_return(body: { id: "42" }.to_json)
    stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "55" }.to_json)
    push
    expect(DiscourseCrm::RecordLink.sole.external_id).to eq("42")
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("ticket_created")
  end

  it "ignores queued work after a portal or category change" do
    link_contact
    SiteSetting.hubspot_portal_id = "999"
    push
    SiteSetting.hubspot_portal_id = "12345"
    topic.update!(category: Fabricate(:category))
    push
    expect(DiscourseCrm::SyncAttempt.count).to eq(0)
  end

  it "keeps a write pending when the returned ticket ID cannot identify a record" do
    link_contact
    ticket =
      stub_request(:post, hubspot_url("objects/tickets")).to_return(body: { id: "unknown" }.to_json)
    2.times { push }
    expect(ticket).to have_been_requested.once
    expect(Hubspot::OutboundTopicsFlow.linked?(topic.reload)).to be(false)
    expect(DiscourseCrm::SyncAttempt.sole.error_class).to eq("Hubspot::TicketDelivery::Unconfirmed")
    expect(first_post.reload.custom_fields[Hubspot::TicketDelivery::PENDING_FIELD]).to eq(
      configuration.account,
    )
  end

  it "allows retries after a rejection but prevents duplicate tickets after a timeout" do
    link_contact
    ticket =
      stub_request(:post, hubspot_url("objects/tickets")).to_return(status: 403).then.to_timeout
    push
    expect(DiscourseCrm::SyncAttempt.last).to be_retryable_post
    2.times { push }
    expect(ticket).to have_been_requested.twice
    expect(DiscourseCrm::SyncAttempt.last).not_to be_retryable_post
  end
end
