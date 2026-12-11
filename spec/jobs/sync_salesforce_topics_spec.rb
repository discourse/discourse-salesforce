# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe Jobs::SyncSalesforceTopics do
  include_context "with salesforce spec helper"

  fab!(:topic)
  fab!(:first_post) { Fabricate(:post, topic:) }
  fab!(:reply) { Fabricate(:post, topic:) }
  fab!(:tag)

  let!(:configuration) do
    Fabricate(
      :sync_configuration,
      kind: "topics",
      object: "Case",
      mappings: [],
      tag_names: [tag.name],
    )
  end

  before do
    SiteSetting.enable_guided_sync_configuration = true
    SiteSetting.salesforce_skip_contact_creation_on_case_sync = true
    topic.tags = [tag]
    stub_request(:get, "#{api_path}/Case/remote-case").to_return(
      body: { CaseNumber: "123", Status: "New" }.to_json,
    )
  end

  it "enrolls untagged topics moved into a selected category without backfilling other topics" do
    support = Fabricate(:category)
    existing = Fabricate(:topic, category: support)
    configuration.update!(category_ids: [support.id], tag_names: [], backfill: false)
    topic.tags = []
    topic.change_category_to_id(support.id)
    expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    expect(existing.reload.salesforce_case_configuration_id).to be_nil
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_contact")
  end

  it "dispatches a registered topic provider independently of Salesforce" do
    flow = Class.new(DiscourseCrm::OutboundTopicsFlow)
    flow.const_set(:PROVIDER, "hubspot")
    flow.const_set(:CONFIGURATION_FIELD, "test_ticket_configuration")
    flow.const_set(:ACCOUNT_FIELD, "test_ticket_account")
    flow.stubs(:objects).returns(["ticket"])
    flow.stubs(:topic_job).returns(Jobs::SyncCaseComments)
    flow.stubs(:reply_job).returns(Jobs::CreateFeedItem)
    flow.stubs(:linked?).returns(true)
    SiteSetting.hubspot_enabled = true
    SiteSetting.hubspot_portal_id = "123"
    Hubspot::SyncProvider.stubs(:flows).returns([flow])
    ticket =
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "123",
        kind: "topics",
        object: "ticket",
        mappings: [],
        tag_names: [tag.name],
      )
    Jobs::DiscourseCrm::SyncOutboundTopics.new.execute(
      configuration_id: ticket.id,
      reason: "backfill",
    )
    expect(topic.reload.custom_fields[flow::CONFIGURATION_FIELD]).to eq(ticket.id.to_s)
    expect(topic.salesforce_case_configuration_id).to be_nil
    expect(Jobs::SyncCaseComments.jobs.last.fetch("args").first).to include(
      "topic_id" => topic.id,
      "configuration_id" => ticket.id,
      "refresh" => true,
    )
    attempt =
      DiscourseCrm::SyncAttempt.record(ticket, nil, error: StandardError.new, post_id: reply.id)
    expect(attempt.retryable_post?).to be(true)
    ticket.flow.retry_post(reply, ticket)
    expect(Jobs::CreateFeedItem.jobs.last.fetch("args").first).to include(
      "post_id" => reply.id,
      "configuration_id" => ticket.id,
    )
  end

  it "waits through repeated checks and resumes a manual configuration when the author links a Contact" do
    configuration.update!(schedule: "manual")
    SiteSetting.salesforce_default_contact_id_for_case_sync = "unrelated-contact"
    create =
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => "authors-contact"),
      ).to_return(body: { id: "remote-case" }.to_json)
    comment =
      stub_request(:post, "#{api_path}/CaseComment").with(
        body: hash_including("ParentId" => "remote-case"),
      ).to_return(body: { id: "comment" }.to_json)
    Fabricate(:post, topic:, post_type: Post.types[:whisper])

    described_class.new.execute(configuration_id: configuration.id, reason: "backfill")
    args = { topic_id: topic.id, configuration_id: configuration.id }
    2.times { Jobs::SyncCase.new.execute(args) }
    expect(create).not_to have_been_requested
    expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
    Jobs::SyncCase.clear
    Salesforce::Lead.link!(topic.user, "authors-lead", created: false)
    Salesforce::Contact.link!(Fabricate(:user), "other-contact", created: false)
    expect(Jobs::SyncCase.jobs).to be_empty
    Salesforce::Contact.link!(topic.user, "authors-contact", created: false)
    expect(Jobs::SyncCase.jobs.map { |job| job["args"].first }).to contain_exactly(
      hash_including("topic_id" => topic.id, "configuration_id" => configuration.id),
    )
    2.times { Jobs::SyncCase.new.execute(args) }
    Jobs::SyncCaseComments.new.execute(topic_id: topic.id)
    expect(Jobs::CreateCaseComment.jobs.map { |job| job["args"].first["post_id"] }).to include(
      reply.id,
    )
    2.times { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }

    expect(create).to have_been_requested.once
    expect(comment).to have_been_requested.once
    expect(
      DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id).pluck(:reason, :post_id),
    ).to contain_exactly(
      ["skipped_waiting_for_contact", first_post.id],
      ["case_created", first_post.id],
      ["comment_created", reply.id],
    )
  end

  it "can explicitly create the author’s Contact when the configuration opts in" do
    Salesforce.seed_groups!
    configuration.update!(create_case_contact: true)
    stub_request(:get, query_path).with(query: hash_including({})).to_return(
      body: { totalSize: 0, records: [] }.to_json,
    )
    contact =
      stub_request(:post, "#{api_path}/Contact").to_return(body: { id: "new-contact" }.to_json)
    create =
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => "new-contact"),
      ).to_return(body: { id: "remote-case" }.to_json)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    expect(contact).to have_been_requested.once
    expect(create).to have_been_requested.once
  end

  context "when Salesforce rejects a Case referencing a deleted Contact" do
    let(:contact_id) { "003000000000001AAA" }
    let(:link_scope) do
      {
        provider: "salesforce",
        account: configuration.account,
        object: "Contact",
        user_id: topic.user_id,
        external_id: contact_id,
      }
    end
    let(:deleted_contact) { { Id: contact_id, IsDeleted: true, MasterRecordId: nil } }
    let(:args) { { topic_id: topic.id, configuration_id: configuration.id } }

    before do
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      Salesforce::Contact.link!(topic.user, contact_id, created: false)
      DiscourseCrm::RecordLink.link!(**link_scope)
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => contact_id),
      ).to_return(status: 400, body: [{ errorCode: "ENTITY_IS_DELETED" }].to_json)
    end

    def stub_deleted_lookup(records)
      stub_request(:get, query_all_path).with(
        query: {
          q: "SELECT Id, IsDeleted, MasterRecordId FROM Contact WHERE Id = '#{contact_id}'",
        },
      ).to_return(body: { records: records }.to_json)
    end

    it "clears confirmed links and waits when Contact creation is disabled" do
      DiscourseCrm::RecordLink.create!(**link_scope, direction: "inbound")
      stub_deleted_lookup([deleted_contact])
      Jobs::SyncCase.new.execute(args)
      expect(topic.user.reload.salesforce_contact_id).to be_blank
      expect(DiscourseCrm::RecordLink.where(**link_scope)).to be_empty
      expect(DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id).last.reason).to eq(
        "skipped_waiting_for_contact",
      )
      expect(a_request(:post, "#{api_path}/Case")).to have_been_made.once
    end

    it "uses a replacement Contact when enabled and creates the Case once" do
      configuration.update!(create_case_contact: true)
      Salesforce.seed_groups!
      stub_deleted_lookup([deleted_contact])
      stub_salesforce_person_lookup("Contact", topic.user.email, id: "replacement")
      create =
        stub_request(:post, "#{api_path}/Case").with(
          body: hash_including("ContactId" => "replacement"),
        ).to_return(body: { id: "remote-case" }.to_json)
      Jobs::SyncCase.new.execute(args)
      expect(Salesforce::Case.find_by!(topic:).contact_id).to eq("replacement")
      expect(create).to have_been_requested.once
    end

    it "stops for review when two Contacts match after removing the deleted link" do
      configuration.update!(create_case_contact: true)
      stub_deleted_lookup([deleted_contact])
      stub_salesforce_person_lookup(
        "Contact",
        topic.user.email,
        records: [{ Id: "first" }, { Id: "second" }],
      )
      expect { Jobs::SyncCase.new.execute(args) }.to raise_error(Salesforce::AmbiguousEmailMatch)
      expect(topic.user.reload.salesforce_contact_id).to be_blank
      expect(a_request(:post, "#{api_path}/Case")).to have_been_made.once
    end

    it "preserves the link when Salesforce cannot confirm deletion or reports a merge" do
      [[], [deleted_contact.merge(MasterRecordId: "003000000000002AAA")]].each do |records|
        stub_deleted_lookup(records)
        expect { Jobs::SyncCase.new.execute(args) }.to raise_error(
          Salesforce::ConfiguredUserSync::MissingLinkedRecord,
        )
        expect(topic.user.reload.salesforce_contact_id).to eq(contact_id)
        expect(DiscourseCrm::RecordLink.exists?(**link_scope)).to be(true)
      end
      expect(a_request(:post, "#{api_path}/Case")).to have_been_made.twice
    end
  end

  context "when automatic Lead conversion is enabled" do
    let(:lead_id) { "00Q000000000001AAA" }
    let(:contact_id) { "003000000000001AAA" }
    let(:soap_url) { "#{instance_url}services/Soap/u/49.0" }

    before do
      Salesforce.seed_groups!
      topic.user.activate
      configuration.update!(create_case_contact: true, convert_lead: true)
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      stub_salesforce_person_lookup("Contact", topic.user.email)
      stub_salesforce_person_lookup("Lead", topic.user.email, id: lead_id)
      stub_request(:get, query_path).with(
        query: {
          q:
            "SELECT MasterLabel FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1",
        },
      ).to_return(body: { records: [{ MasterLabel: "Ready & qualified" }] }.to_json)
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => contact_id),
      ).to_return(body: { id: "remote-case" }.to_json)
    end

    def deliver
      Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    end

    it "converts once, links the Contact and records why the Lead was converted" do
      request =
        stub_request(:post, soap_url)
          .with do |req|
            doc = Nokogiri.XML(req.body).remove_namespaces!
            doc.at_xpath("//sessionId").text == access_token &&
              doc.at_xpath("//leadId").text == lead_id &&
              doc.at_xpath("//doNotCreateOpportunity").text == "true" &&
              doc.at_xpath("//convertedStatus").text == "Ready & qualified"
          end
          .to_return(body: <<~XML)
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
          <convertLeadResponse xmlns="urn:partner.soap.sforce.com"><result>
            <contactId>#{contact_id}</contactId><leadId>#{lead_id}</leadId><success>true</success>
          </result></convertLeadResponse>
        </s:Body></s:Envelope>
      XML
      2.times { deliver }
      expect(request).to have_been_requested.once
      expect(topic.user.reload.salesforce_contact_id).to eq(contact_id)
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(
        DiscourseCrm::RecordLink.find_by!(object: "Lead", user_id: topic.user_id).converted_to_id,
      ).to eq(contact_id)
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).pluck(:reason)).to include(
        "case_lead_converted",
        "case_created",
      )
    end

    it "recovers a lost conversion response by checking the same Lead before creating the Case" do
      conversion = stub_request(:post, soap_url).to_timeout
      stub_request(:get, "#{api_path}/Lead/#{lead_id}").to_return(
        body: { Id: lead_id, IsConverted: true, ConvertedContactId: contact_id }.to_json,
      )
      deliver
      expect(conversion).to have_been_requested.once
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).pluck(:reason)).to include(
        "case_lead_conversion_confirmed",
      )
    end

    it "reuses an existing Contact before looking for a Lead" do
      stub_salesforce_person_lookup("Contact", topic.user.email, id: contact_id)
      deliver
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(a_request(:post, soap_url)).not_to have_been_made
    end

    it "records ambiguous Leads and sends no writes" do
      stub_salesforce_person_lookup(
        "Lead",
        topic.user.email,
        records: [{ Id: lead_id }, { Id: "00Q000000000002AAA" }],
      )
      expect { deliver }.to raise_error(Salesforce::AmbiguousEmailMatch)
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).last.error_class).to eq(
        "Salesforce::AmbiguousEmailMatch",
      )
      expect(a_request(:post, soap_url)).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
    end

    it "stops before conversion if the matching Lead differs from the author’s linked Lead" do
      topic.user.upsert_custom_fields(Salesforce::Lead::ID_FIELD => "00Q000000000002AAA")
      expect { deliver }.to raise_error(Salesforce::LeadConversionReconciliationError)
      expect(a_request(:post, soap_url)).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
    end

    it "keeps normal Contact creation when no Lead matches" do
      stub_salesforce_person_lookup("Lead", topic.user.email)
      stub_request(:post, "#{api_path}/Contact").to_return(body: { id: contact_id }.to_json)
      deliver
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(a_request(:post, soap_url)).not_to have_been_made
    end

    it "does not convert a Lead for an unverified author" do
      topic.user.update!(active: false)
      stub_request(:post, "#{api_path}/Contact").to_return(body: { id: contact_id }.to_json)
      deliver
      expect(a_request(:post, soap_url)).not_to have_been_made
    end

    it "preserves the Lead and reports a rejected conversion without creating a fallback Contact" do
      stub_request(:post, soap_url).to_return(body: <<~XML)
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
          <convertLeadResponse xmlns="urn:partner.soap.sforce.com"><result>
            <errors><statusCode>INSUFFICIENT_ACCESS_OR_READONLY</statusCode></errors><success>false</success>
          </result></convertLeadResponse>
        </s:Body></s:Envelope>
      XML
      expect { deliver }.to raise_error(Salesforce::InvalidApiResponse)
      expect(topic.user.reload.salesforce_contact_id).to be_nil
      expect(
        DiscourseCrm::SyncAttempt.where(post_id: first_post.id).last.diagnostics["codes"],
      ).to eq(["INSUFFICIENT_ACCESS_OR_READONLY"])
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
    end
  end

  it "uses a Contact matched by the current account’s inbound user sync" do
    topic.user.activate
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    Jobs::SyncCase.clear
    Salesforce::RecordImport.new(Fabricate(:salesforce_pull_configuration)).import_page(
      [
        {
          "Id" => "pulled-contact",
          "Email" => topic.user.email,
          "SystemModstamp" => Time.current.iso8601,
        },
      ],
    )
    expect(Jobs::SyncCase.jobs.map { |job| job["args"].first }).to contain_exactly(
      hash_including("topic_id" => topic.id, "configuration_id" => configuration.id),
    )
    create =
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => "pulled-contact"),
      ).to_return(body: { id: "remote-case" }.to_json)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    expect(create).to have_been_requested.once
  end

  it "does not use a Contact link from a different Salesforce account" do
    DiscourseCrm::RecordLink.link!(
      provider: "salesforce",
      account: "other-account",
      object: "Contact",
      user_id: topic.user_id,
      external_id: "foreign-contact",
    )
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "foreign-contact")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_contact")
    expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
  end

  it "enrolls on a new tag match, routes pending replies to the Case, and ignores disabled backfill" do
    configuration.update!(backfill: false)
    described_class.new.execute(configuration_id: configuration.id, reason: "backfill")
    described_class.new.execute(configuration_id: configuration.id, reason: "scheduled")
    expect(Jobs::SyncCase.jobs).to be_empty

    DiscourseEvent.trigger(
      :topic_tags_changed,
      topic,
      old_tag_names: [],
      new_tag_names: [tag.name],
      user: topic.user,
    )
    DiscourseEvent.trigger(:post_created, reply.reload, {})
    expect(Jobs::CreateFeedItem.jobs).to be_empty
    expect(Jobs::SyncCase.jobs).to be_present

    configuration.update!(active: false)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    expect(Salesforce::Case.where(topic_id: topic.id)).to be_empty
  end

  it "reuses a Case and existing comment links when enabling a backfill" do
    record = Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    reply.upsert_custom_fields(Salesforce::CaseComment::ID_FIELD => "existing-comment")
    described_class.new.execute(configuration_id: configuration.id, reason: "backfill")
    Jobs::SyncCase.new.execute(
      topic_id: topic.id,
      configuration_id: configuration.id,
      refresh: true,
    )
    Jobs::SyncCaseComments.new.execute(topic_id: topic.id)
    expect(Jobs::CreateCaseComment.jobs).to be_empty
    expect(Salesforce::Case.find_by(topic_id: topic.id)).to eq(record)
    expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
  end

  it "keeps the last sync time and a single skipped entry across repeated daily-limit checks" do
    SiteSetting.salesforce_max_feed_items_per_day = 0
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    configuration.update!(last_synced_at: 1.day.ago)
    last_sync = configuration.reload.last_synced_at
    2.times { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }
    expect(configuration.reload.last_synced_at).to eq_time(last_sync)
    expect(
      DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id, post_id: reply.id).pluck(
        :reason,
      ),
    ).to eq(["skipped_rate_limit"])
    expect(a_request(:post, "#{api_path}/CaseComment")).not_to have_been_made
  end

  it "refreshes multiple linked Cases, including reopened Cases, with one Salesforce request" do
    configuration.update!(schedule: "hourly")
    records =
      [topic, Fabricate(:topic)].map.with_index do |t, index|
        Fabricate(:post, topic: t) unless t.first_post
        Salesforce::OutboundTopicsFlow.enroll(t, configuration)
        Fabricate(:salesforce_case, topic: t, uid: "50000000000000#{index}AAA", status: "Closed")
      end
    stub_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Case")
      .with(query: hash_including("fields" => "Id,CaseNumber,Status"))
      .to_return do |request|
        ids = CGI.parse(request.uri.query).fetch("ids").first.split(",")
        { body: ids.map { |id| { Id: id, CaseNumber: "123", Status: "Reopened" } }.to_json }
      end
    Jobs::SyncCase.clear
    described_class.new.execute(configuration_id: configuration.id, reason: "scheduled")
    expect(Jobs::SyncCase.jobs).to be_empty
    args = Jobs::RefreshSalesforceCases.jobs.last["args"].first
    Jobs::RefreshSalesforceCases.new.execute(args.symbolize_keys)
    expect(records.map { |record| record.reload.status }).to eq(%w[Reopened Reopened])
    expect(Jobs::SyncCaseComments.jobs.map { |job| job["args"].first["topic_id"] }).to include(
      *records.map(&:topic_id),
    )
    expect(a_request(:get, %r{/composite/sobjects/Case})).to have_been_made.once
    expect(a_request(:get, %r{/sobjects/Case/500})).not_to have_been_made
  end

  it "discards a fetched status if the topic is deleted while the refresh is in flight" do
    configuration.update!(schedule: "hourly")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    id = "500000000000001AAA"
    record = Fabricate(:salesforce_case, topic:, uid: id, status: "New")
    stub_request(:get, %r{/composite/sobjects/Case}).to_return do
      topic.trash!
      { body: [{ Id: id, CaseNumber: "123", Status: "Closed" }].to_json }
    end
    Jobs::RefreshSalesforceCases.new.execute(
      configuration_id: configuration.id,
      topic_ids: [topic.id],
    )
    expect(record.reload.status).to eq("New")
  end

  it "can retry a rejected reply without resending the Case" do
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    request =
      stub_request(:post, "#{api_path}/CaseComment")
        .to_return(status: 429)
        .then
        .to_return(body: { id: "comment" }.to_json)
    expect { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }.to raise_error(
      Salesforce::InvalidApiResponse,
    )
    Jobs::CreateCaseComment.new.execute(post_id: reply.id)
    expect(request).to have_been_requested.twice
    expect(reply.reload.custom_fields[Salesforce::CaseComment::ID_FIELD]).to eq("comment")
  end

  it "keeps a linked conversation pinned to its original Salesforce instance" do
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    Discourse.redis.set(Salesforce::Api::ACCESS_TOKEN_KEY, access_token)
    SiteSetting.salesforce_instance_url = "https://other.example.com"
    configuration.update!(account: SiteSetting.salesforce_instance_url)
    expect { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }.to raise_error(
      Discourse::InvalidParameters,
    )
    expect(a_request(:post, %r{/sobjects/CaseComment})).not_to have_been_made
  end

  it "stops queued Case and reply deliveries after a topic becomes a private message" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    topic.update_columns(archetype: Archetype.private_message, category_id: nil)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    Jobs::CreateCaseComment.new.execute(post_id: reply.id, configuration_id: configuration.id)
    expect(Salesforce::OutboundTopicsFlow.owned_topics(configuration)).not_to include(topic)
    expect(a_request(:post, %r{/sobjects/Case})).not_to have_been_made
  end

  it "keeps a write pending when Salesforce returns success without a usable Case or reply ID" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    create =
      stub_request(:post, "#{api_path}/Case").to_return(body: { id: nil, success: true }.to_json)
    2.times do
      expect {
        Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
      }.to raise_error(Salesforce::CaseDelivery::Unconfirmed)
    end
    expect(create).to have_been_requested.once
    expect(Salesforce::Case.exists?(topic_id: topic.id)).to be(false)
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    comment = stub_request(:post, "#{api_path}/CaseComment").to_return(status: 204)
    2.times do
      expect { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }.to raise_error(
        Salesforce::CaseDelivery::Unconfirmed,
      )
    end
    expect(comment).to have_been_requested.once
  end

  it "holds ambiguous writes across retries and records the affected post" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    create = stub_request(:post, "#{api_path}/Case").to_timeout
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    2.times do
      expect {
        Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id)
      }.to raise_error(Salesforce::CaseDelivery::Unconfirmed)
    end
    expect(create).to have_been_requested.once
    expect(DiscourseCrm::SyncAttempt.last).to have_attributes(
      post_id: first_post.id,
      outcome: "failed",
      error_class: "Salesforce::CaseDelivery::Unconfirmed",
    )
  end
end
