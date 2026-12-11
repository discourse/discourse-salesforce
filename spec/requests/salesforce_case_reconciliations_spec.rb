# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe Salesforce::CaseReconciliationsController do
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
      tag_names: ["support"],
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
    expect(first_post.reload.custom_fields).not_to have_key(Salesforce::CaseDelivery::PENDING_FIELD)
    expect(topic.reload.has_salesforce_case).to be_truthy
    expect(Jobs::SyncCaseComments.jobs.last["args"].first).to include("topic_id" => topic.id)
    expect(a_request(:post, "#{api_path}/Case")).not_to have_been_made
    resolve(attempt, confirmed_absent: true)
    expect(response).to have_http_status(:conflict)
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
