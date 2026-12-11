# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe PostsController do
  include_context "with salesforce spec helper"

  fab!(:author) { Fabricate(:user, refresh_auto_groups: true) }
  fab!(:recipient) { Fabricate(:user, refresh_auto_groups: true) }

  describe "#create" do
    before do
      Jobs.run_immediately!
      author.salesforce_lead_id = "lead_123"
      author.save_custom_fields
      sign_in(author)
    end

    it "routes a newly tagged topic and a reply posted before Case creation to one Case" do
      Jobs.run_later!
      SiteSetting.tagging_enabled = true
      SiteSetting.enable_guided_sync_configuration = true
      SiteSetting.salesforce_skip_contact_creation_on_case_sync = true
      admin = Fabricate(:admin)
      admin.upsert_custom_fields(Salesforce::Contact::ID_FIELD => "admin-contact")
      sign_in(admin)
      tag = Fabricate(:tag)
      SiteSetting.salesforce_automatic_case_sync_tags = tag.name
      configuration =
        Fabricate(
          :sync_configuration,
          kind: "topics",
          object: "Case",
          mappings: [],
          tag_names: [tag.name],
          backfill: false,
        )
      post "/posts.json",
           params: {
             title: "Help with a Salesforce support request",
             raw: "I need help with this support request.",
             tags: [tag.name],
           }
      expect(response).to have_http_status(:ok)
      topic_id = response.parsed_body.fetch("topic_id")
      expect(Jobs::SyncCase.jobs.sole["args"].first).to include(
        "topic_id" => topic_id,
        "configuration_id" => configuration.id,
      )
      post "/posts.json", params: { topic_id:, raw: "Here are the additional details for support." }
      expect(response).to have_http_status(:ok)
      expect(Jobs::CreateFeedItem.jobs).to be_empty

      request =
        stub_request(:post, "#{api_path}/Case").to_return(body: { id: "remote-case" }.to_json)
      stub_request(:get, "#{api_path}/Case/remote-case").to_return(
        body: { CaseNumber: "123", Status: "New" }.to_json,
      )
      jobs = Jobs::SyncCase.jobs.map { |job| job["args"].first.with_indifferent_access }
      jobs.each { |args| Jobs::SyncCase.new.execute(args) }
      expect(request).to have_been_requested.once
      expect(Jobs::SyncCaseComments.jobs).to be_present
    end

    it "does not export private message contents to Salesforce" do
      private_message_body = "Private message only for the recipient"
      salesforce_feed_item =
        stub_request(:post, "#{api_path}/FeedItem").with(
          body: /"Body":"#{private_message_body}"/,
        ).to_return(status: 200, body: { id: "feed_item_123" }.to_json)

      post "/posts.json",
           params: {
             raw: private_message_body,
             title: "A private message title",
             archetype: Archetype.private_message,
             target_recipients: recipient.username,
           }

      expect(response.status).to eq(200)
      expect(response.parsed_body["id"]).to be_present
      expect(salesforce_feed_item).not_to have_been_requested
    end
  end
end
