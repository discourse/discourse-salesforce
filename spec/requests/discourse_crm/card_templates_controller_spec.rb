# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplatesController do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:user)
  fab!(:group) { Fabricate(:group, name: "enterprise") }

  let!(:configuration) { Fabricate(:hubspot_card_pull) }
  let(:layout) do
    {
      badge_property: "contact.lifecyclestage",
      highlight_property: "company.plan_tier",
      tag_properties: ["contact.is_champion"],
      details: [{ property: "contact.jobtitle", label: "Role" }],
      sections: [{ title: "Account", fields: [{ property: "company.name" }] }],
    }
  end

  before { sign_in(admin) }

  describe "#index" do
    it "lists card templates with their state, the groups that can see them, the pull configurations and their properties" do
      card_template = Fabricate(:crm_card_template, configuration:, group_ids: [group.id], **layout)
      Fabricate(:crm_segment, configuration:, card_template:)

      get "/salesforce/admin/guided-sync/card-templates.json"

      expect(response.status).to eq(200)
      expect(response.parsed_body["card_templates"]).to eq(
        [
          {
            "id" => card_template.id,
            "name" => "Enterprise card",
            "configuration_id" => configuration.id,
            "configuration_name" => "Import contacts",
            "badge_property" => "contact.lifecyclestage",
            "heading_property" => nil,
            "subheading_property" => nil,
            "highlight_property" => "company.plan_tier",
            "tag_properties" => ["contact.is_champion"],
            "details" => [{ "property" => "contact.jobtitle", "label" => "Role" }],
            "sections" => [
              { "title" => "Account", "fields" => [{ "property" => "company.name" }] },
            ],
            "group_ids" => [group.id],
            "segment_count" => 1,
            "updated_at" => card_template.reload.updated_at.as_json,
            "connection_changed" => false,
            "missing_properties" => [],
          },
        ],
      )
      expect(response.parsed_body["groups"]).to eq(
        DiscourseCrm::CardTemplate.available_groups.map(&:stringify_keys),
      )
      expect(response.parsed_body["configurations"]).to eq(
        [{ "id" => configuration.id, "name" => "Import contacts", "provider" => "hubspot" }],
      )
      expect(
        response.parsed_body["properties"].map { |property| property.slice("id", "label", "type") },
      ).to eq(
        [
          { "id" => "contact.lifecyclestage", "label" => "Lifecycle stage", "type" => "picklist" },
          { "id" => "contact.jobtitle", "label" => "Job title", "type" => "text" },
          { "id" => "contact.is_champion", "label" => "Champion", "type" => "boolean" },
          { "id" => "company.name", "label" => "Company name", "type" => "text" },
          { "id" => "company.plan_tier", "label" => "Plan tier", "type" => "picklist" },
        ],
      )
    end

    it "counts no segments for a card template that none uses" do
      Fabricate(:crm_card_template, configuration:)

      get "/salesforce/admin/guided-sync/card-templates.json"

      expect(response.parsed_body["card_templates"].first["segment_count"]).to eq(0)
    end

    it "flags a card template whose pull was configured under a previous portal" do
      card_template = Fabricate(:crm_card_template, configuration:)
      configuration.update_columns(account: "99999")

      get "/salesforce/admin/guided-sync/card-templates.json"

      expect(response.parsed_body["configurations"]).to be_empty
      expect(response.parsed_body["card_templates"].first).to include(
        "id" => card_template.id,
        "connection_changed" => true,
      )
    end

    it "flags a card template that uses a property that is no longer pulled" do
      card_template = Fabricate(:crm_card_template, configuration:, **layout)
      configuration.update!(
        mappings: [{ "id" => 1, "object" => "contact", "source" => "lifecyclestage" }],
      )

      get "/salesforce/admin/guided-sync/card-templates.json"

      expect(response.status).to eq(200)
      expect(response.parsed_body["card_templates"].first).to include(
        "id" => card_template.id,
        "missing_properties" => %w[
          company.plan_tier
          contact.is_champion
          contact.jobtitle
          company.name
        ],
      )
    end

    it "is hidden from non-admins and while the feature is off" do
      sign_in(user)
      get "/salesforce/admin/guided-sync/card-templates.json"
      expect(response.status).to eq(403)

      sign_in(admin)
      SiteSetting.enable_guided_sync_configuration = false
      get "/salesforce/admin/guided-sync/card-templates.json"
      expect(response.status).to eq(404)
      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "Enterprise card",
           },
           as: :json
      expect(response.status).to eq(404)
    end
  end

  describe "#create" do
    it "creates a card template and returns it" do
      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "Enterprise card",
             group_ids: [group.id, Group::AUTO_GROUPS[:admins]],
             **layout,
           },
           as: :json

      expect(response.status).to eq(201)
      expect(response.parsed_body).to include(
        "name" => "Enterprise card",
        "configuration_id" => configuration.id,
        "configuration_name" => "Import contacts",
        "badge_property" => "contact.lifecyclestage",
        "heading_property" => nil,
        "subheading_property" => nil,
        "highlight_property" => "company.plan_tier",
        "tag_properties" => ["contact.is_champion"],
        "details" => [{ "property" => "contact.jobtitle", "label" => "Role" }],
        "sections" => [{ "title" => "Account", "fields" => [{ "property" => "company.name" }] }],
        "group_ids" => [group.id, Group::AUTO_GROUPS[:admins]],
        "segment_count" => 0,
        "connection_changed" => false,
        "missing_properties" => [],
      )
      expect(DiscourseCrm::CardTemplate.find(response.parsed_body["id"]).configuration).to eq(
        configuration,
      )
    end

    it "rejects a blank name and a detail row without a property with a 400" do
      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "",
             details: [{ label: "Role" }],
           },
           as: :json

      expect(response.status).to eq(400)
      expect(response.parsed_body["errors"]).to contain_exactly(
        "Name can't be blank",
        "Details[0] property can't be blank",
      )
    end

    it "rejects malformed sections with a 422 instead of saving what it can" do
      field = { property: "company.name" }

      [
        ["Account"],
        [{ title: "Account", fields: [] }],
        [{ title: "Account", fields: [field, "company.plan_tier"] }],
        [{ title: "Account", fields: [field.merge(label: "Company")] }],
        [{ title: "Account", fields: [field], icon: "building" }],
        [{ title: { text: "Account" }, fields: [field] }],
        [{ fields: [field] }],
      ].each do |sections|
        post "/salesforce/admin/guided-sync/card-templates.json",
             params: {
               configuration_id: configuration.id,
               name: "Enterprise card",
               sections:,
             },
             as: :json

        expect(response.status).to eq(422)
        expect(response.parsed_body["errors"]).to eq(
          [
            "Sections must each have a title of at most 60 characters and 1 to 20 different pulled properties",
          ],
        )
      end
      expect(DiscourseCrm::CardTemplate.count).to eq(0)
    end

    it "rejects an unpulled property and an unknown group with a 422" do
      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "Cities",
             heading_property: "contact.city",
           },
           as: :json
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq(
        [
          "contact.city is not pulled from the CRM. Add it to the pull or remove it from the template.",
        ],
      )

      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "Hidden",
             group_ids: [-1],
           },
           as: :json
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq(["Group ids must only name groups that exist"])
    end

    it "refuses to create a card template without a pull" do
      DiscourseCrm::SyncConfiguration.delete_all

      post "/salesforce/admin/guided-sync/card-templates.json",
           params: {
             configuration_id: configuration.id,
             name: "Enterprise card",
           },
           as: :json

      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq(
        ["Set up a pull from the CRM before creating contact templates."],
      )
    end
  end

  describe "#update" do
    it "updates the card template and keeps its pull configuration" do
      card_template = Fabricate(:crm_card_template, configuration:, group_ids: [group.id])

      put "/salesforce/admin/guided-sync/card-templates/#{card_template.id}.json",
          params: {
            configuration_id: -1,
            name: "Renamed card",
            **layout,
          },
          as: :json

      expect(response.status).to eq(200)
      expect(response.parsed_body).to include(
        "id" => card_template.id,
        "name" => "Renamed card",
        "configuration_id" => configuration.id,
        "badge_property" => "contact.lifecyclestage",
        "highlight_property" => "company.plan_tier",
        "tag_properties" => ["contact.is_champion"],
        "details" => [{ "property" => "contact.jobtitle", "label" => "Role" }],
        "sections" => [{ "title" => "Account", "fields" => [{ "property" => "company.name" }] }],
        "group_ids" => [],
      )
    end

    it "rejects a blank name with a 400 and an invalid layout with a 422" do
      card_template = Fabricate(:crm_card_template, configuration:)

      put "/salesforce/admin/guided-sync/card-templates/#{card_template.id}.json",
          params: {
            name: "",
          },
          as: :json
      expect(response.status).to eq(400)
      expect(response.parsed_body["errors"]).to eq(["Name can't be blank"])

      put "/salesforce/admin/guided-sync/card-templates/#{card_template.id}.json",
          params: {
            name: "Renamed card",
            tag_properties: (1..6).map { |index| "contact.property_#{index}" },
          },
          as: :json
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq(["Tag properties can have at most 5 properties"])
    end

    it "returns 404 for an unknown card template" do
      put "/salesforce/admin/guided-sync/card-templates/0.json", params: { name: "Renamed card" }

      expect(response.status).to eq(404)
    end
  end

  describe "#destroy" do
    it "deletes the card template" do
      card_template = Fabricate(:crm_card_template, configuration:)

      delete "/salesforce/admin/guided-sync/card-templates/#{card_template.id}.json"

      expect(response.status).to eq(204)
      expect(DiscourseCrm::CardTemplate.exists?(card_template.id)).to eq(false)
    end

    it "returns 404 for an unknown card template" do
      delete "/salesforce/admin/guided-sync/card-templates/0.json"

      expect(response.status).to eq(404)
    end
  end

  describe "#samples" do
    fab!(:sample_user) { Fabricate(:verified_user, name: "Sam Sample") }

    it "returns the linked users of a pull with the values a card shows for them" do
      Fabricate(
        :crm_record,
        object: "company",
        external_id: "acme",
        data: {
          "plan_tier" => "enterprise",
        },
      )
      Fabricate(
        :crm_record,
        external_id: "501",
        company_external_id: "acme",
        data: {
          "lifecyclestage" => "lead",
          "jobtitle" => "CTO",
          "is_champion" => "true",
        },
      )
      Fabricate(:crm_record_link, user_id: sample_user.id, external_id: "501")

      get "/salesforce/admin/guided-sync/card-templates/samples.json",
          params: {
            configuration_id: configuration.id,
          }

      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq(
        "samples" => [
          {
            "id" => sample_user.id,
            "username" => sample_user.username,
            "name" => "Sam Sample",
            "avatar_template" => sample_user.avatar_template,
            "example" => false,
            "values" => {
              "contact.lifecyclestage" => "Lead",
              "contact.jobtitle" => "CTO",
              "contact.is_champion" => "Champion",
              "company.plan_tier" => "Enterprise",
            },
            "detail_values" => {
              "contact.lifecyclestage" => "Lead",
              "contact.jobtitle" => "CTO",
              "contact.is_champion" => "Yes",
              "company.plan_tier" => "Enterprise",
            },
          },
        ],
      )
    end

    it "returns an example contact while the pull has linked no users" do
      get "/salesforce/admin/guided-sync/card-templates/samples.json",
          params: {
            configuration_id: configuration.id,
          }

      expect(response.status).to eq(200)
      expect(response.parsed_body["samples"]).to eq(
        [
          {
            "id" => "example",
            "username" => "Example contact",
            "name" => "Example contact",
            "avatar_template" => User.default_template("Example contact"),
            "example" => true,
            "values" => {
              "contact.lifecyclestage" => "Lifecycle stage",
              "contact.jobtitle" => "Job title",
              "contact.is_champion" => "Champion",
              "company.name" => "Company name",
              "company.plan_tier" => "Plan tier",
            },
            "detail_values" => {
              "contact.lifecyclestage" => "Example value",
              "contact.jobtitle" => "Example value",
              "contact.is_champion" => "Example value",
              "company.name" => "Example value",
              "company.plan_tier" => "Example value",
            },
          },
        ],
      )
    end

    it "rejects a missing configuration with a 400 and an unusable pull with a 422" do
      get "/salesforce/admin/guided-sync/card-templates/samples.json"
      expect(response.status).to eq(400)
      expect(response.parsed_body["errors"]).to eq(["Configuration can't be blank"])

      DiscourseCrm::SyncConfiguration.delete_all
      get "/salesforce/admin/guided-sync/card-templates/samples.json",
          params: {
            configuration_id: configuration.id,
          }
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"]).to eq(
        ["Set up a pull from the CRM before creating contact templates."],
      )
    end

    it "is forbidden for non-admins" do
      sign_in(user)

      get "/salesforce/admin/guided-sync/card-templates/samples.json",
          params: {
            configuration_id: configuration.id,
          }

      expect(response.status).to eq(403)
    end
  end
end
