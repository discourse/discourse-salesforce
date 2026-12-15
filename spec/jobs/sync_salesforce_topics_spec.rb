# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe Jobs::DiscourseCrm::SyncOutboundTopics do
  include_context "with salesforce spec helper"

  fab!(:topic)
  fab!(:first_post) { Fabricate(:post, topic:) }
  fab!(:reply) { Fabricate(:post, topic:) }
  fab!(:tag)

  let!(:configuration) do
    Fabricate(:sync_configuration, kind: "topics", object: "Case", mappings: [], tag_ids: [tag.id])
  end

  before do
    SiteSetting.enable_guided_sync_configuration = true
    SiteSetting.salesforce_skip_contact_creation_on_case_sync = true
    topic.tags = [tag]
    stub_request(:get, "#{api_path}/Case/remote-case").to_return(
      body: { CaseNumber: "123", Status: "New" }.to_json,
    )
  end

  def sync_case(refresh: false)
    Jobs::SyncCase.new.execute(topic_id: topic.id, configuration_id: configuration.id, refresh:)
  end

  it "backfills the renamed tag and ignores a new tag with its former name" do
    old_name = tag.name
    tag.update!(name: "renamed-support")
    other = Fabricate(:topic)
    other.tags = [Fabricate(:tag, name: old_name)]

    described_class.new.execute(configuration_id: configuration.id, reason: "backfill")

    expect(configuration.reload.tag_names).to eq([tag.name])
    expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    expect(other.reload.salesforce_case_configuration_id).to be_nil
  end

  it "resumes a topic waiting for email verification when a Contact is linked" do
    configuration.update!(create_contact: true, schedule: "manual")
    topic.user.email_tokens.delete_all
    Fabricate(:email_token, user: topic.user)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    sync_case
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_email")
    Jobs::SyncCase.clear
    stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)

    Salesforce::Contact.link!(topic.user, "linked-contact", created: false)
    Jobs::SyncCase.new.execute(Jobs::SyncCase.jobs.sole["args"].first.symbolize_keys)

    expect(topic.reload.salesforce_case.contact_id).to eq("linked-contact")
  end

  it "enrolls untagged topics moved into a selected category without backfilling other topics" do
    support = Fabricate(:category)
    existing = Fabricate(:topic, category: support)
    configuration.update!(category_ids: [support.id], tag_ids: [], backfill: false)
    topic.tags = []
    topic.change_category_to_id(support.id)
    expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    expect(existing.reload.salesforce_case_configuration_id).to be_nil
    sync_case
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_contact")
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
    2.times { sync_case }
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
    2.times { sync_case }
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

  it "creates the author’s Contact and resumes only their other waiting topics" do
    Salesforce.seed_groups!
    topic.user.activate
    configuration.update!(create_contact: true)
    stub_request(:get, query_path).with(query: hash_including({})).to_return(
      body: { totalSize: 0, records: [] }.to_json,
    )
    contact =
      stub_request(:post, "#{api_path}/Contact").to_return(body: { id: "new-contact" }.to_json)
    create =
      stub_request(:post, "#{api_path}/Case").with(
        body: hash_including("ContactId" => "new-contact"),
      ).to_return(body: { id: "remote-case" }.to_json)
    other = Fabricate(:topic, user: topic.user)
    other.tags = [tag]
    Salesforce::OutboundTopicsFlow.enroll(other, configuration)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    Jobs::SyncCase.clear
    sync_case
    expect(Jobs::SyncCase.jobs.sole["args"].first["topic_id"]).to eq(other.id)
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

    before do
      topic.user.activate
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
      sync_case
      expect(topic.user.reload.salesforce_contact_id).to be_blank
      expect(DiscourseCrm::RecordLink.where(**link_scope)).to be_empty
      expect(DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id).last.reason).to eq(
        "skipped_waiting_for_contact",
      )
      expect(a_request(:post, "#{api_path}/Case")).to have_been_made.once
    end

    it "uses a replacement Contact when enabled and creates the Case once" do
      configuration.update!(create_contact: true)
      Salesforce.seed_groups!
      stub_deleted_lookup([deleted_contact])
      stub_salesforce_person_lookup("Contact", topic.user.email, id: "replacement")
      create =
        stub_request(:post, "#{api_path}/Case").with(
          body: hash_including("ContactId" => "replacement"),
        ).to_return(body: { id: "remote-case" }.to_json)
      sync_case
      expect(Salesforce::Case.find_by!(topic:).contact_id).to eq("replacement")
      expect(create).to have_been_requested.once
    end

    it "stops for review when two Contacts match after removing the deleted link" do
      configuration.update!(create_contact: true)
      stub_deleted_lookup([deleted_contact])
      stub_salesforce_person_lookup(
        "Contact",
        topic.user.email,
        records: [{ Id: "first" }, { Id: "second" }],
      )
      expect { sync_case }.to raise_error(Salesforce::AmbiguousEmailMatch)
      expect(topic.user.reload.salesforce_contact_id).to be_blank
      expect(a_request(:post, "#{api_path}/Case")).to have_been_made.once
    end

    it "preserves the link when Salesforce cannot confirm deletion or reports a merge" do
      [[], [deleted_contact.merge(MasterRecordId: "003000000000002AAA")]].each do |records|
        stub_deleted_lookup(records)
        expect { sync_case }.to raise_error(Salesforce::ConfiguredUserSync::MissingLinkedRecord)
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
      configuration.update!(create_contact: true, convert_lead: true)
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

    it "stops if Lead conversion is disabled during lookup" do
      stub_request(:get, query_path)
        .with(query: hash_including("q" => /FROM LeadStatus/))
        .to_return do
          configuration.update!(convert_lead: false)
          { body: { records: [{ MasterLabel: "Qualified" }] }.to_json }
        end

      sync_case

      expect(a_request(:post, soap_url)).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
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
      2.times { sync_case }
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
      sync_case
      expect(conversion).to have_been_requested.once
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).pluck(:reason)).to include(
        "case_lead_conversion_confirmed",
      )
    end

    it "reuses an existing Contact before looking for a Lead" do
      stub_salesforce_person_lookup("Contact", topic.user.email, id: contact_id)
      sync_case
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(a_request(:post, soap_url)).not_to have_been_made
    end

    it "records ambiguous Leads and sends no writes" do
      stub_salesforce_person_lookup(
        "Lead",
        topic.user.email,
        records: [{ Id: lead_id }, { Id: "00Q000000000002AAA" }],
      )
      expect { sync_case }.to raise_error(Salesforce::AmbiguousEmailMatch)
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).last.error_class).to eq(
        "Salesforce::AmbiguousEmailMatch",
      )
      expect(a_request(:post, soap_url)).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
    end

    it "keeps normal Contact creation when no Lead matches" do
      stub_salesforce_person_lookup("Lead", topic.user.email)
      stub_request(:post, "#{api_path}/Contact").to_return(body: { id: contact_id }.to_json)
      sync_case
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
      expect(a_request(:post, soap_url)).not_to have_been_made
    end

    it "waits for email verification before matching a Contact and resumes without a schedule" do
      configuration.update!(schedule: "manual")
      topic.user.email_tokens.delete_all
      token = Fabricate(:email_token, user: topic.user)
      stub_salesforce_person_lookup("Contact", topic.user.email, id: contact_id)
      Jobs::SyncCase.clear

      sync_case
      expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_email")
      expect(a_request(:any, %r{/services/})).not_to have_been_made
      expect(topic.user.reload.salesforce_contact_id).to be_blank

      EmailToken.confirm(token.token, scope: EmailToken.scopes[:signup])
      Jobs::SyncCase.new.execute(Jobs::SyncCase.jobs.sole["args"].first.symbolize_keys)
      expect(topic.reload.salesforce_case.contact_id).to eq(contact_id)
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
      expect { sync_case }.to raise_error(Salesforce::InvalidApiResponse)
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
    sync_case
    expect(create).to have_been_requested.once
  end

  %w[created matched].each do |source|
    it "does not reuse a Contact #{source} by topic sync after switching Salesforce accounts" do
      Salesforce.seed_groups!
      topic.user.activate
      configuration.update!(create_contact: true)
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      if source == "created"
        stub_salesforce_person_lookup("Contact", topic.user.email)
        stub_request(:post, "#{api_path}/Contact").to_return(body: { id: "first-contact" }.to_json)
      else
        stub_salesforce_person_lookup("Contact", topic.user.email, id: "first-contact")
      end
      stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)
      sync_case
      expect(topic.reload.salesforce_case.contact_id).to eq("first-contact")

      SiteSetting.salesforce_instance_url = "https://second.my.salesforce.com/"
      other = Fabricate(:topic, user: topic.user)
      other_post = Fabricate(:post, topic: other, user: topic.user)
      other.tags = [tag]
      Jobs::CreateFeedItem.new.execute(post_id: other_post.id)
      expect { Salesforce::Case.sync!(other, acting_user: Discourse.system_user) }.to raise_error(
        Salesforce::Case::ConfigurationUnavailable,
      )
      target =
        Fabricate(
          :sync_configuration,
          kind: "topics",
          object: "Case",
          mappings: [],
          tag_ids: [tag.id],
          account: SiteSetting.salesforce_instance_url,
          create_contact: false,
        )
      Salesforce::OutboundTopicsFlow.enroll(other, target)
      Jobs::SyncCase.new.execute(topic_id: other.id, configuration_id: target.id)
      expect(DiscourseCrm::SyncAttempt.where(configuration_id: target.id).last.reason).to eq(
        "skipped_waiting_for_contact",
      )
      expect(other.reload.salesforce_case).to be_nil
    end
  end

  it "queues Case sync on edit only for topics with an automatic sync tag" do
    SiteSetting.salesforce_automatic_case_sync_tags = ""
    PostRevisor.new(reply).revise!(reply.user, raw: "Edited without any automatic sync tags.")
    expect(Jobs::SyncCase.jobs).to be_empty

    SiteSetting.salesforce_automatic_case_sync_tags = "another-tag"
    PostRevisor.new(reply).revise!(reply.user, raw: "Edited with a different automatic sync tag.")
    expect(Jobs::SyncCase.jobs).to be_empty

    SiteSetting.salesforce_automatic_case_sync_tags = tag.name
    PostRevisor.new(reply).revise!(reply.user, raw: "Edited with a matching automatic sync tag.")
    expect(Jobs::SyncCase.jobs.sole.fetch("args").first).to include("topic_id" => topic.id)
  end

  it "records an interrupted write once so an administrator can reconcile it" do
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    first_post.upsert_custom_fields(
      Salesforce::CaseDelivery::PENDING_FIELD => configuration.account,
    )
    2.times { sync_case }
    attempt = DiscourseCrm::SyncAttempt.where(post_id: first_post.id).sole
    expect(Salesforce::CaseReconciliation.available?(attempt)).to be(true)
    expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
  end

  it "enrolls newly tagged topics without backfill and stops delivery when paused" do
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
    expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    configuration.update!(active: false)
    sync_case
    expect(Salesforce::Case.where(topic_id: topic.id)).to be_empty
  end

  it "queues comments once on creation and ignores the job if ownership changes" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)

    sync_case(refresh: true)

    args = Jobs::SyncCaseComments.jobs.sole.fetch("args").first
    expect(args).to include("topic_id" => topic.id, "configuration_id" => configuration.id)
    topic.upsert_custom_fields(Salesforce::OutboundTopicsFlow::CONFIGURATION_FIELD => "999999")
    Jobs::SyncCaseComments.new.execute(args.symbolize_keys)
    expect(Jobs::CreateCaseComment.jobs).to be_empty
  end

  it "reuses a Case and existing comment links when enabling a backfill" do
    record = Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    reply.upsert_custom_fields(Salesforce::CaseComment::ID_FIELD => "existing-comment")
    described_class.new.execute(configuration_id: configuration.id, reason: "backfill")
    sync_case(refresh: true)
    expect(Jobs::SyncCaseComments.jobs.sole.fetch("args").first).to include(
      "topic_id" => topic.id,
      "configuration_id" => configuration.id,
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

  it "keeps tag and configuration queries constant as a backfill page grows" do
    query_count =
      lambda do
        track_sql_queries do
          described_class.new.execute(configuration_id: configuration.id, reason: "backfill")
        end.grep(/FROM "(crm_sync_configurations|tags)"/i).size
      end
    single_topic_count = query_count.call
    topics = [topic] + Fabricate.times(3, :topic)
    topics.each { |item| item.tags = [tag] }
    Jobs::SyncCase.clear

    expect(query_count.call).to eq(single_topic_count)
    expect(Jobs::SyncCase.jobs.map { |job| job["args"].first["topic_id"] }).to match_array(
      topics.map(&:id),
    )
  end

  context "when a topic moves between configured categories" do
    let(:billing) { Fabricate(:category) }
    let!(:destination) do
      Fabricate(
        :sync_configuration,
        kind: "topics",
        object: "Case",
        mappings: [],
        category_ids: [billing.id],
      )
    end

    before do
      topic.update!(category: Fabricate(:category))
      configuration.update!(category_ids: [topic.category_id])
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    end

    it "creates the Case under the new configuration when the author gets a Contact" do
      sync_case
      expect(DiscourseCrm::SyncAttempt.last.reason).to eq("skipped_waiting_for_contact")
      topic.change_category_to_id(billing.id)
      expect(topic.reload.salesforce_case_configuration_id).to eq(destination.id.to_s)
      Jobs::SyncCase.clear
      stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)

      Salesforce::Contact.link!(topic.user, "author-contact", created: false)
      Jobs::SyncCase.new.execute(Jobs::SyncCase.jobs.sole["args"].first.symbolize_keys)

      expect(topic.reload.salesforce_case.uid).to eq("remote-case")
      expect(DiscourseCrm::SyncAttempt.last.configuration_id).to eq(destination.id)
    end

    it "does not link or update the Contact or create a Case after a move during lookup" do
      Salesforce.seed_groups!
      topic.user.activate
      topic.user.update!(name: "Demo Author")
      SiteSetting.salesforce_contact_sync_mode = "overwrite"
      SiteSetting.salesforce_contact_sync_fields = "FirstName"
      configuration.update!(create_contact: true)
      stub_request(:get, query_path)
        .with(query: hash_including("q" => /FROM Contact/))
        .to_return do
          Topic.find(topic.id).change_category_to_id(billing.id)
          { body: { totalSize: 1, records: [{ Id: "003000000000001AAA" }] }.to_json }
        end

      sync_case

      expect(topic.reload.salesforce_case_configuration_id).to eq(destination.id.to_s)
      expect(topic.user.reload.salesforce_contact_id).to be_nil
      expect(a_request(:patch, "#{api_path}/Contact/003000000000001AAA")).not_to have_been_made
      expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
      expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
      expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id)).to be_empty
    end

    it "retries a rejected Case under the new owner when the topic moves during creation" do
      topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
      stub_request(:post, "#{api_path}/Case").to_return do
        Topic.find(topic.id).change_category_to_id(billing.id)
        { status: 400, body: [{ errorCode: "REQUIRED_FIELD_MISSING" }].to_json }
      end
      expect { sync_case }.to raise_error(Salesforce::InvalidApiResponse)
      Jobs::SyncCase.clear

      configuration.flow.retry_post(first_post, configuration)

      expect(topic.reload.salesforce_case_configuration_id).to eq(destination.id.to_s)
      expect(Jobs::SyncCase.jobs.sole["args"].first["configuration_id"]).to eq(destination.id)
    end

    it "waits for confirmed absence before retrying under the new owner" do
      topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
      stub_request(:post, "#{api_path}/Case").to_timeout
      sync_case
      attempt = DiscourseCrm::SyncAttempt.last
      topic.change_category_to_id(billing.id)
      expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
      Jobs::SyncCase.clear

      Salesforce::CaseReconciliation.resolve!(attempt, remote_id: nil, confirmed_absent: true)

      expect(topic.reload.salesforce_case_configuration_id).to eq(destination.id.to_s)
      expect(Jobs::SyncCase.jobs.sole["args"].first["configuration_id"]).to eq(destination.id)
    end

    it "keeps an existing Case with its owner during a move and backfill" do
      Fabricate(:salesforce_case, topic:)
      topic.change_category_to_id(billing.id)
      described_class.new.execute(configuration_id: destination.id, reason: "backfill")
      expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    end
  end

  it "moves a waiting topic to an overlapping rule without enrolling unrelated existing topics" do
    SiteSetting.tagging_enabled = true
    other_tag = Fabricate(:tag)
    destination =
      Fabricate(
        :sync_configuration,
        kind: "topics",
        object: "Case",
        mappings: [],
        tag_ids: [other_tag.id],
        backfill: false,
      )
    existing = Fabricate(:topic)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    [topic, existing].each do |item|
      item.tags = [tag, other_tag]
      DiscourseTagging.tag_topic_by_names(
        item,
        Guardian.new(Discourse.system_user),
        [other_tag.name],
      )
    end
    expect(topic.reload.salesforce_case_configuration_id).to eq(destination.id.to_s)
    expect(existing.reload.salesforce_case_configuration_id).to be_nil
  end

  it "preserves paused ownership during overlapping backfills until the owner is deleted" do
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    configuration.update!(active: false)
    other =
      Fabricate(
        :sync_configuration,
        kind: "topics",
        object: "Case",
        mappings: [],
        tag_ids: [tag.id],
      )
    Jobs::SyncCase.clear

    described_class.new.execute(configuration_id: other.id, reason: "backfill")
    expect(topic.reload.salesforce_case_configuration_id).to eq(configuration.id.to_s)
    expect(Jobs::SyncCase.jobs).to be_empty

    configuration.destroy!
    described_class.new.execute(configuration_id: other.id, reason: "backfill")
    expect(topic.reload.salesforce_case_configuration_id).to eq(other.id.to_s)
    expect(Jobs::SyncCase.jobs.sole["args"].first["configuration_id"]).to eq(other.id)
  end

  %i[salesforce_enabled enable_guided_sync_configuration].each do |setting|
    it "skips queued refreshes when #{setting} is turned off" do
      configuration.update!(schedule: "hourly")
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      Fabricate(:salesforce_case, topic:, uid: "remote-case")
      described_class.new.execute(configuration_id: configuration.id, reason: "scheduled")
      args = Jobs::RefreshSalesforceCases.jobs.sole["args"].first

      SiteSetting.public_send("#{setting}=", false)
      Jobs::RefreshSalesforceCases.new.execute(args.symbolize_keys)

      expect(a_request(:any, %r{/services/})).not_to have_been_made
      expect(Jobs::SyncCaseComments.jobs).to be_empty
    end
  end

  context "when authentication switches Salesforce instances" do
    let(:api_response_body) do
      { access_token:, instance_url: "https://other.salesforce.com/" }.to_json
    end

    it "keeps the author's email out of the new instance" do
      topic.user.activate
      configuration.update!(create_contact: true)
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)

      sync_case

      expect(configuration.connection_changed?).to be(true)
      expect(a_request(:any, %r{/services/data/})).not_to have_been_made
    end

    it "stops the refresh before sending Case IDs or scheduling comments" do
      configuration.update!(schedule: "hourly")
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      Fabricate(:salesforce_case, topic:, uid: "remote-case")

      Jobs::RefreshSalesforceCases.new.execute(
        configuration_id: configuration.id,
        topic_ids: [topic.id],
      )

      expect(configuration.connection_changed?).to be(true)
      expect(a_request(:get, %r{/composite/sobjects/Case})).not_to have_been_made
      expect(Jobs::SyncCaseComments.jobs).to be_empty
    end
  end

  it "logs one recovery instruction per uncertain legacy Case and reply" do
    SiteSetting.salesforce_automatic_case_sync_tags = tag.name
    create = stub_request(:post, "#{api_path}/Case").to_timeout
    comment = stub_request(:post, "#{api_path}/CaseComment").to_timeout
    logs =
      track_log_messages do
        2.times { Jobs::SyncCase.new.execute(topic_id: topic.id) }
        Fabricate(:salesforce_case, topic:, uid: "remote-case")
        topic.upsert_custom_fields("has_salesforce_case" => true)
        2.times { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }
      end

    expect(create).to have_been_requested.once
    expect(comment).to have_been_requested.once
    [first_post, reply].each do |post|
      expect(
        logs.warnings.count { |line| line.include?("salesforce:reconcile_case_write[#{post.id},") },
      ).to eq(1)
    end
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
    expect(Salesforce::OutboundTopicsFlow.owned_topics(configuration)).not_to include(topic)
    expect { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }.to raise_error(
      Discourse::InvalidParameters,
    )
    expect(a_request(:post, %r{/sobjects/CaseComment})).not_to have_been_made
  end

  it "stops queued Case and reply deliveries after a topic becomes a private message" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    topic.update_columns(archetype: Archetype.private_message, category_id: nil)
    sync_case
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
    2.times { sync_case }
    expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).count).to eq(1)
    expect(create).to have_been_requested.once
    expect(Salesforce::Case.exists?(topic_id: topic.id)).to be(false)
    Fabricate(:salesforce_case, topic:, uid: "remote-case")
    topic.upsert_custom_fields("has_salesforce_case" => true)
    comment = stub_request(:post, "#{api_path}/CaseComment").to_return(status: 204)
    2.times { Jobs::CreateCaseComment.new.execute(post_id: reply.id) }
    expect(DiscourseCrm::SyncAttempt.where(post_id: reply.id).count).to eq(1)
    expect(comment).to have_been_requested.once
  end

  it "resumes a pending Case only after an administrator confirms it was not created" do
    topic.user.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "author-contact")
    create = stub_request(:post, "#{api_path}/Case").to_timeout
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    2.times { sync_case }
    expect(DiscourseCrm::SyncAttempt.where(post_id: first_post.id).count).to eq(1)
    expect(create).to have_been_requested.once
    attempt = DiscourseCrm::SyncAttempt.last
    expect(attempt).to have_attributes(
      post_id: first_post.id,
      outcome: "failed",
      error_class: "Salesforce::CaseDelivery::Unconfirmed",
    )

    Salesforce::CaseReconciliation.resolve!(attempt, remote_id: nil, confirmed_absent: true)
    stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)
    sync_case
    expect(Salesforce::Case.find_by!(topic: topic).uid).to eq("remote-case")
    expect(DiscourseCrm::SyncAttempt.last.reason).to eq("case_created")
  end
end
