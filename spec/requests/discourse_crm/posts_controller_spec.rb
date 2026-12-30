# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe PostsController do
  include_context "with hubspot spec helper"

  fab!(:viewers, :group)
  fab!(:viewer) { Fabricate(:user, groups: [viewers]) }
  fab!(:author) { Fabricate(:verified_user, groups: [viewers], refresh_auto_groups: true) }
  fab!(:topic)
  fab!(:author_post) { Fabricate(:post, topic:, user: author) }

  let!(:configuration) do
    Fabricate(
      :hubspot_sync_configuration,
      mappings: [{ "id" => 1, "object" => "contact", "source" => "lifecyclestage" }],
    )
  end
  let!(:card_template) do
    Fabricate(
      :crm_card_template,
      configuration:,
      badge_property: "contact.lifecyclestage",
      group_ids: [viewers.id],
    )
  end
  let!(:segment) { Fabricate(:crm_segment, configuration:, card_template:) }

  before do
    Fabricate(:crm_record, external_id: "501", data: { "lifecyclestage" => "lead" })
    Fabricate(:crm_record_link, user_id: author.id, external_id: "501")
    segment.members.create!(user: author)
  end

  def crm_queries(&request)
    track_sql_queries(&request).select { |query| query.include?("crm_") }
  end

  describe "#show" do
    it "includes the author's card for a viewer who may see it" do
      sign_in(viewer)

      get "/posts/#{author_post.id}.json"

      expect(response.parsed_body.dig("crm_card", "badge")).to eq("lead")
    end
  end

  describe "#create" do
    it "includes the author's card with the post they just created" do
      sign_in(author)

      post "/posts.json", params: { topic_id: topic.id, raw: "Here is what we learned so far." }

      expect(response.parsed_body.dig("crm_card", "badge")).to eq("lead")
    end
  end

  # Core has no plugin hook to preload data for post lists outside a topic view, so a card on
  # each listed post would cost queries per post. Only topic pages show the card, and those
  # preload it. This applies to #latest and #user_posts_feed.
  describe "#latest" do
    it "leaves cards out of the list so that its queries do not grow with the number of posts" do
      sign_in(viewer)

      queries = crm_queries { get "/posts.json" }

      posts = response.parsed_body["latest_posts"]
      expect(posts.map { |listed| listed["id"] }).to include(author_post.id)
      expect(posts.map { |listed| listed.key?("crm_card") }).to all(eq(false))
      expect(queries).to be_empty
    end
  end

  describe "#user_posts_feed" do
    before { SiteSetting.hide_new_user_profiles = false }

    it "leaves cards out of the list so that its queries do not grow with the number of posts" do
      sign_in(viewer)

      queries = crm_queries { get "/u/#{author.username}/activity.json" }

      posts = response.parsed_body
      expect(posts.map { |listed| listed["id"] }).to contain_exactly(author_post.id)
      expect(posts.map { |listed| listed.key?("crm_card") }).to all(eq(false))
      expect(queries).to be_empty
    end
  end
end
