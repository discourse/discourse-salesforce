# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::TopicReconciliationsController do
  include_context "with salesforce spec helper"

  fab!(:admin)
  fab!(:topic)
  fab!(:first_post) { Fabricate(:post, topic:) }
  fab!(:reply) { Fabricate(:post, topic:) }
  let!(:configuration) do
    Fabricate(
      :sync_configuration,
      kind: "topics",
      object: "Case",
      mappings: [],
      tag_ids: [Fabricate(:tag).id],
    )
  end
  let(:case_id) { "500000000000001AAA" }
  let(:comment_id) { "00a000000000002AAA" }

  before do
    SiteSetting.enable_guided_sync_configuration = true
    sign_in(admin)
    topic.upsert_custom_fields(
      Salesforce::OutboundTopicsFlow::CONFIGURATION_FIELD => configuration.id.to_s,
      Salesforce::OutboundTopicsFlow::ACCOUNT_FIELD => configuration.account,
    )
  end

  def uncertain(post)
    post.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => "true")
    DiscourseCrm::SyncAttempt.record(
      configuration,
      nil,
      post_id: post.id,
      error: Salesforce::CaseDelivery::Unconfirmed.new,
    )
  end

  def resolve(attempt, **params)
    post "/salesforce/admin/guided-sync/activity/#{attempt.id}/reconcile.json",
         params: params,
         as: :json
  end

  describe "#create" do
    context "when authentication switches Salesforce instances" do
      let(:api_response_body) do
        { access_token:, instance_url: "https://other.salesforce.com/" }.to_json
      end

      it "keeps the pending write without looking up the Case in the new instance" do
        attempt = uncertain(first_post)
        resolve(attempt, remote_id: case_id)

        expect(response).to have_http_status(:conflict)
        expect(configuration.connection_changed?).to be(true)
        expect(a_request(:get, %r{/sobjects/Case/})).not_to have_been_made
        expect(attempt.reload.pending_case_write).to be_present
      end
    end

    it "adopts an accepted Case after the create response was lost, including its current status" do
      attempt = uncertain(first_post)
      stub_request(:get, "#{api_path}/Case/#{case_id}").to_return(
        body: {
          Id: case_id,
          CaseNumber: "42",
          Status: "Closed",
          Description: "#{Discourse.base_url}/t/previous-title/#{topic.id}/1\n\nFirst post",
          Subject: topic.title,
        }.to_json,
      )
      resolve(attempt, remote_id: case_id)
      expect(response).to have_http_status(:ok)
      expect(Salesforce::Case.find_by!(topic: topic)).to have_attributes(
        uid: case_id,
        status: "Closed",
        number: "42",
      )
      expect(first_post.reload.custom_fields).not_to have_key(
        Salesforce::CaseDelivery::PENDING_FIELD,
      )
      expect(topic.reload.has_salesforce_case).to be_truthy
      expect(Jobs::SyncCaseComments.jobs.last["args"].first).to include("topic_id" => topic.id)
      expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
      resolve(attempt, confirmed_absent: true)
      expect(response).to have_http_status(:conflict)
    end

    it "preserves the original Case until a pending reply is reconciled and allows relinking" do
      SiteSetting.salesforce_case_unlink_allowed_groups = "admins"
      original = Fabricate(:salesforce_case, topic:, uid: case_id)
      topic.upsert_custom_fields("has_salesforce_case" => true)
      attempt = uncertain(reply)

      delete "/salesforce/cases/#{original.id}.json"
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body.fetch("errors")).to eq(
        [I18n.t("salesforce.error.unlink_pending_reply")],
      )
      expect(topic.reload.salesforce_case.uid).to eq(case_id)
      expect(Salesforce::CaseReconciliation.available?(attempt.reload)).to be(true)

      stub_request(:get, "#{api_path}/CaseComment/#{comment_id}").to_return(
        body: { Id: comment_id, ParentId: case_id, CommentBody: reply.full_url }.to_json,
      )
      resolve(attempt, remote_id: comment_id)
      expect(response).to have_http_status(:ok)
      delete "/salesforce/cases/#{original.id}.json"
      expect(response).to have_http_status(:no_content)

      Fabricate(:salesforce_case, topic:, uid: "new-case")
      topic.upsert_custom_fields("has_salesforce_case" => true)
      create =
        stub_request(:post, "#{api_path}/CaseComment").with(
          body: hash_including("ParentId" => "new-case"),
        ).to_return(body: { id: "new-comment" }.to_json)
      Jobs::CreateCaseComment.new.execute(post_id: reply.id)
      expect(create).to have_been_requested.once
    end

    it "requires both the parent Case and post link when adopting a reply" do
      Fabricate(:salesforce_case, topic: topic, uid: case_id)
      attempt = uncertain(reply)
      url = "#{api_path}/CaseComment/#{comment_id}"
      body = { Id: comment_id, ParentId: case_id, CommentBody: "reply\n\n#{reply.full_url}" }
      [
        body.merge(ParentId: "500000000000002AAA"),
        body.merge(CommentBody: first_post.full_url),
      ].each do |wrong|
        stub_request(:get, url).to_return(body: wrong.to_json)
        resolve(attempt, remote_id: comment_id)
        expect(response).to have_http_status(:conflict)
        expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present
      end
      stub_request(:get, url).to_return(body: body.to_json)
      resolve(attempt, remote_id: comment_id)
      expect(response).to have_http_status(:ok)
      expect(reply.reload.custom_fields[Salesforce::CaseComment::ID_FIELD]).to eq(comment_id)
      expect(a_request(:post, "#{api_path}/CaseComment")).not_to have_been_made
    end

    it "clears a confirmed absence without retrying when the topic no longer matches" do
      resolve(uncertain(first_post), confirmed_absent: true)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("message")).to eq(
        I18n.t("discourse_crm.sync_activity.errors.topic_out_of_scope"),
      )
      expect(first_post.reload.custom_fields).not_to have_key(
        Salesforce::CaseDelivery::PENDING_FIELD,
      )
      expect(Jobs::SyncCase.jobs).to be_empty
    end

    it "prevents moderators from clearing a pending write even when they can create Cases" do
      SiteSetting.salesforce_allow_moderators_to_create_cases = true
      attempt = uncertain(first_post)
      sign_in(Fabricate(:moderator))

      resolve(attempt, confirmed_absent: true)

      expect(response).to have_http_status(:forbidden)
      expect(first_post.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present
      expect(Jobs::SyncCase.jobs).to be_empty
    end

    it "requires an admin's explicit confirmation before retrying a never-accepted reply" do
      Fabricate(:salesforce_case, topic: topic, uid: case_id)
      topic.upsert_custom_fields("has_salesforce_case" => true)
      attempt = uncertain(reply)
      resolve(attempt)
      expect(response).to have_http_status(:bad_request)
      sign_in(Fabricate(:user))
      resolve(attempt, confirmed_absent: true)
      expect(response).not_to have_http_status(:ok)
      expect(reply.reload.custom_fields[Salesforce::CaseDelivery::PENDING_FIELD]).to be_present
      sign_in(admin)
      resolve(attempt, confirmed_absent: true)
      expect(response).to have_http_status(:ok)
      args = Jobs::CreateCaseComment.jobs.last["args"].first
      stub_request(:post, "#{api_path}/CaseComment").to_return(body: { id: comment_id }.to_json)
      2.times { Jobs::CreateCaseComment.new.execute(args.symbolize_keys) }
      expect(a_request(:post, "#{api_path}/CaseComment")).to have_been_made.once
      expect(reply.reload.custom_fields[Salesforce::CaseComment::ID_FIELD]).to eq(comment_id)
    end
  end
end
