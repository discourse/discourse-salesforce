# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::CardsController do
  include_context "with hubspot spec helper"

  fab!(:viewers, :group)
  fab!(:viewer) { Fabricate(:user, groups: [viewers]) }
  fab!(:outsider, :user)
  fab!(:author, :verified_user)
  fab!(:post) { Fabricate(:post, user: author) }

  let!(:configuration) { Fabricate(:hubspot_card_pull) }
  let!(:card_template) do
    Fabricate(
      :crm_card_template,
      configuration:,
      sections: [
        {
          "title" => "Role",
          "fields" => [
            { "property" => "contact.jobtitle" },
            { "property" => "contact.lifecyclestage" },
          ],
        },
      ],
      group_ids: [viewers.id],
    )
  end
  let!(:segment) { Fabricate(:crm_segment, configuration:, card_template:) }
  let!(:record) do
    Fabricate(
      :crm_record,
      external_id: "500",
      data: {
        "jobtitle" => "CTO",
      },
      pulled_at: Time.utc(2026, 12, 29, 10),
    )
  end

  before do
    Fabricate(:crm_record_link, user_id: author.id, external_id: "500")
    segment.members.create!(user: author)
  end

  describe "#show" do
    it "returns the sections of the post author's card and when the record was last pulled" do
      sign_in(viewer)

      get "/salesforce/posts/#{post.id}/crm-card.json"

      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq(
        "sections" => [
          { "title" => "Role", "fields" => [{ "label" => "Job title", "value" => "CTO" }] },
        ],
        "synced_at" => "2026-12-29T10:00:00.000Z",
      )
    end

    it "returns 404 to users who cannot see the card, for authors without one and for posts the user cannot see" do
      sign_in(outsider)
      get "/salesforce/posts/#{post.id}/crm-card.json"
      expect(response.status).to eq(404)

      sign_in(viewer)
      get "/salesforce/posts/#{Fabricate(:post).id}/crm-card.json"
      expect(response.status).to eq(404)

      get "/salesforce/posts/#{Fabricate(:private_message_post, user: author).id}/crm-card.json"
      expect(response.status).to eq(404)

      get "/salesforce/posts/-1/crm-card.json"
      expect(response.status).to eq(404)
    end

    it "requires a logged in user" do
      get "/salesforce/posts/#{post.id}/crm-card.json"

      expect(response.status).to eq(403)
    end
  end
end
