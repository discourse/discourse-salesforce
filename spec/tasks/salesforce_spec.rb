# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "salesforce:prune_dead_associations" do
  include_context "with salesforce spec helper"

  fab!(:user)
  fab!(:leads_group, :group)

  let(:contact_id) { "003000000000001" }
  let(:lead_id) { "00Q000000000001" }
  let(:case_id) { "500000000000001" }
  let!(:salesforce_case) { Fabricate(:salesforce_case, uid: case_id) }

  before do
    SiteSetting.salesforce_leads_enabled = false
    SiteSetting.salesforce_leads_group_id = leads_group.id
    user.upsert_custom_fields(
      Salesforce::Contact::ID_FIELD => contact_id,
      Salesforce::Lead::ID_FIELD => lead_id,
    )
    stub_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Contact").with(
      query: {
        fields: "Id",
        ids: contact_id,
      },
    ).to_return(status: 200, body: [nil].to_json)
    stub_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Case").with(
      query: {
        fields: "Id",
        ids: case_id,
      },
    ).to_return(status: 200, body: [nil].to_json)
    stub_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Lead").to_return(
      status: 400,
      body: %([{"errorCode":"INVALID_TYPE","message":"Lead is unavailable"}]),
    )
  end

  it "cleans Contacts and Cases while retaining disabled Lead links" do
    output =
      stub_const(Object, :ENV, ENV.to_h.merge("DRY_RUN" => nil)) do
        capture_stdout { invoke_rake_task("salesforce:prune_dead_associations") }
      end

    expect(output).to include(
      "Pruned 1 user links, 0 post references, 1 case links, and 0 settings.",
    )
    expect(user.reload.salesforce_contact_id).to be_nil
    expect(user.salesforce_lead_id).to eq(lead_id)
    expect(Salesforce::Case.exists?(salesforce_case.id)).to eq(false)
    expect(
      a_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Lead"),
    ).not_to have_been_made
  end

  it "reports and keeps a Case with an unconfirmed reply" do
    topic = salesforce_case.topic
    Fabricate(:post, topic:)
    reply = Fabricate(:post, topic:)
    topic.upsert_custom_fields(Salesforce::OutboundTopicsFlow::ACCOUNT_FIELD => instance_url)
    reply.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => instance_url)

    output = capture_stdout { invoke_rake_task("salesforce:prune_dead_associations") }

    expect(output).to include("Skipped topic #{topic.id}")
    expect(Salesforce::Case.exists?(salesforce_case.id)).to be(true)
    expect(topic.reload.custom_fields[Salesforce::OutboundTopicsFlow::ACCOUNT_FIELD]).to eq(
      instance_url,
    )
    expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to eq(instance_url)
  end

  it "reports and prunes guided-only links and fingerprints while Salesforce is disabled" do
    SiteSetting.salesforce_enabled = false
    user.user_custom_fields.where(name: Salesforce::Contact::ID_FIELD).delete_all
    salesforce_case.destroy!
    scope = { provider: "salesforce", account: instance_url, object: "Contact", user_id: user.id }
    DiscourseCrm::RecordLink.link!(**scope, external_id: contact_id)
    configuration = Fabricate(:sync_configuration, object: "Contact", account: instance_url)
    DiscourseCrm::SyncState.store(configuration.id, user.id, fingerprint: "previous")
    fingerprint = -> do
      DiscourseCrm::SyncState.find_by(configuration: configuration, user_id: user.id).fingerprint
    end

    dry_run_output =
      stub_const(Object, :ENV, ENV.to_h.merge("DRY_RUN" => "1")) do
        capture_stdout { invoke_rake_task("salesforce:prune_dead_associations") }
      end

    expect(dry_run_output).to include("dead contact #{contact_id}", "Dry run: nothing removed.")
    expect(dry_run_output).not_to include("No dead links found.")
    expect(DiscourseCrm::RecordLink.find_by(**scope).external_id).to eq(contact_id)
    expect(fingerprint.call).to eq("previous")

    output =
      stub_const(Object, :ENV, ENV.to_h.merge("DRY_RUN" => nil)) do
        capture_stdout { invoke_rake_task("salesforce:prune_dead_associations") }
      end

    expect(output).to include("dead contact #{contact_id}", "Pruned 1 user links")
    expect(DiscourseCrm::RecordLink.find_by(**scope)).to be_nil
    expect(fingerprint.call).to be_nil
  end

  it "reports Contacts and Cases without querying disabled Leads in a dry run" do
    output =
      stub_const(Object, :ENV, ENV.to_h.merge("DRY_RUN" => "1")) do
        capture_stdout { invoke_rake_task("salesforce:prune_dead_associations") }
      end

    expect(output).to include(
      "dead contact #{contact_id}",
      "dead case #{case_id}",
      "Dry run: nothing removed.",
    )
    expect(user.reload.salesforce_contact_id).to eq(contact_id)
    expect(user.salesforce_lead_id).to eq(lead_id)
    expect(Salesforce::Case.exists?(salesforce_case.id)).to eq(true)
    expect(
      a_request(:get, "#{instance_url}services/data/v49.0/composite/sobjects/Lead"),
    ).not_to have_been_made
  end
end

RSpec.describe "salesforce:reconcile_case_write" do
  include_context "with salesforce spec helper"

  fab!(:first_post, :post)
  fab!(:reply) { Fabricate(:post, topic: first_post.topic) }

  it "links a verified legacy Case without sending another create request" do
    id = "500000000000001AAA"
    first_post.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => "true")
    stub_request(:get, "#{api_path}/Case/#{id}").to_return(
      body: { Id: id, CaseNumber: "42", Status: "New", Description: first_post.full_url }.to_json,
    )
    capture_stdout { invoke_rake_task("salesforce:reconcile_case_write", first_post.id, id) }
    expect(first_post.topic.reload.salesforce_case.uid).to eq(id)
    expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
  end

  context "with a pending guided Case" do
    let(:configuration) do
      Fabricate(:sync_configuration, kind: "topics", object: "Case", mappings: [])
    end
    let(:topic) { first_post.topic }
    let(:id) { "500000000000001AAA" }

    before do
      SiteSetting.enable_guided_sync_configuration = true
      Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
      first_post.upsert_custom_fields(
        Salesforce::CaseDelivery::PENDING_FIELD => configuration.account,
      )
    end

    it "requires active configurations to use guided reconciliation" do
      expect {
        invoke_rake_task("salesforce:reconcile_case_write", first_post.id, "confirmed_absent")
      }.to raise_error(Salesforce::CaseReconciliation::Conflict)
      expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present
    end

    %i[paused deleted].each do |state|
      context "when the configuration is #{state}" do
        before do
          state == :paused ? configuration.update!(active: false) : configuration.destroy!
          Jobs::SyncCase.clear
        end

        it "links only a verified Case without resuming delivery" do
          data = { Id: id, CaseNumber: "42", Status: "New", Description: reply.full_url }
          url = "#{api_path}/Case/#{id}"
          stub_request(:get, url).to_return(body: data.to_json)
          expect {
            invoke_rake_task("salesforce:reconcile_case_write", first_post.id, id)
          }.to raise_error(Salesforce::CaseReconciliation::Conflict)

          stub_request(:get, url).to_return(
            body: data.merge(Description: first_post.full_url).to_json,
          )
          capture_stdout { invoke_rake_task("salesforce:reconcile_case_write", first_post.id, id) }
          expect(topic.reload.salesforce_case.uid).to eq(id)
          expect(topic.salesforce_case_configuration_id).to eq(configuration.id.to_s)
          expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
          expect(Jobs::SyncCase.jobs).to be_empty
          expect(Jobs::SyncCaseComments.jobs).to be_empty
          expect(Jobs::CreateCaseComment.jobs).to be_empty
        end

        it "clears a confirmed absence without retrying" do
          capture_stdout do
            invoke_rake_task("salesforce:reconcile_case_write", first_post.id, "confirmed_absent")
          end
          expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
          expect(Jobs::SyncCase.jobs).to be_empty
        end
      end
    end

    it "preserves the marker if the Salesforce account changes after deletion" do
      configuration.destroy!
      SiteSetting.salesforce_instance_url = "https://other.example.com"
      expect {
        invoke_rake_task("salesforce:reconcile_case_write", first_post.id, "confirmed_absent")
      }.to raise_error(Salesforce::CaseReconciliation::Conflict)
      expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present
    end
  end

  it "allows an operator to resolve a missing reply after configuration deletion without retrying" do
    SiteSetting.enable_guided_sync_configuration = true
    configuration = Fabricate(:sync_configuration, kind: "topics", object: "Case", mappings: [])
    topic = first_post.topic
    record = Fabricate(:salesforce_case, topic:)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    reply.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => configuration.account)
    configuration.destroy!

    capture_stdout do
      invoke_rake_task("salesforce:reconcile_case_write", reply.id, "confirmed_absent")
    end

    expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
    expect(Jobs::CreateCaseComment.jobs).to be_empty
    expect { record.unlink! }.to change(Salesforce::Case, :count).by(-1)
  end

  it "keeps a deleted reply on its original Case until an operator resolves it without resending" do
    SiteSetting.enable_guided_sync_configuration = true
    configuration = Fabricate(:sync_configuration, kind: "topics", object: "Case", mappings: [])
    topic = first_post.topic
    record = Fabricate(:salesforce_case, topic:)
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    reply.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => configuration.account)
    reply.trash!

    expect { record.unlink! }.to raise_error(Salesforce::Case::PendingReply)
    capture_stdout do
      invoke_rake_task("salesforce:reconcile_case_write", reply.id, "confirmed_absent")
    end
    expect(reply.reload).to be_trashed
    expect(reply.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
    expect(Jobs::CreateCaseComment.jobs).to be_empty
    expect { record.unlink! }.to change(Salesforce::Case, :count).by(-1)
  end

  it "checks the parent Case when recovering a reply for a disabled configuration" do
    SiteSetting.enable_guided_sync_configuration = true
    configuration = Fabricate(:sync_configuration, kind: "topics", object: "Case", mappings: [])
    topic = first_post.topic
    record = Fabricate(:salesforce_case, topic:, uid: "500000000000001AAA")
    Salesforce::OutboundTopicsFlow.enroll(topic, configuration)
    reply.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => configuration.account)
    configuration.update!(active: false)
    id = "00a000000000002AAA"
    url = "#{api_path}/CaseComment/#{id}"
    comment = { Id: id, ParentId: record.uid, CommentBody: reply.full_url }
    stub_request(:get, url).to_return(body: comment.merge(ParentId: "500000000000002AAA").to_json)

    expect { invoke_rake_task("salesforce:reconcile_case_write", reply.id, id) }.to raise_error(
      Salesforce::CaseReconciliation::Conflict,
    )
    expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present

    stub_request(:get, url).to_return(body: comment.to_json)
    capture_stdout { invoke_rake_task("salesforce:reconcile_case_write", reply.id, id) }
    expect(reply.reload.custom_fields[Salesforce::CaseComment::ID_FIELD]).to eq(id)
    expect(reply.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
    expect(Jobs::CreateCaseComment.jobs).to be_empty
  end

  it "queues a legacy reply only after the operator confirms it is absent" do
    reply.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => "true")
    capture_stdout do
      invoke_rake_task("salesforce:reconcile_case_write", reply.id, "confirmed_absent")
    end
    expect(Jobs::CreateCaseComment.jobs.last.fetch("args").first).to include("post_id" => reply.id)
    expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_nil
  end
end
