# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplate do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:group)
  fab!(:member) { Fabricate(:user, groups: [group]) }
  fab!(:user)

  let!(:configuration) do
    Fabricate(
      :hubspot_sync_configuration,
      mappings: [
        { "id" => 1, "object" => "contact", "source" => "lifecyclestage" },
        { "id" => 2, "object" => "contact", "source" => "jobtitle" },
        { "id" => 3, "object" => "contact", "source" => "is_champion" },
        { "id" => 4, "object" => "company", "source" => "plan_tier" },
      ],
      property_metadata: {
        "contact" => {
          "lifecyclestage" => {
            "label" => "Lifecycle stage",
            "type" => "picklist",
          },
          "jobtitle" => {
            "label" => "Job title",
            "type" => "text",
          },
          "is_champion" => {
            "label" => "Champion",
            "type" => "boolean",
          },
        },
        "company" => {
          "plan_tier" => {
            "label" => "Plan tier",
            "type" => "picklist",
          },
        },
      },
    )
  end
  let(:template) { Fabricate.build(:crm_card_template, configuration:) }

  describe "validations" do
    it "belongs to a pull that matches users" do
      template.configuration = nil
      expect(template).to be_invalid

      [Fabricate(:sync_configuration), Fabricate(:hubspot_company_pull)].each do |other|
        template.configuration = other
        expect(template).to be_invalid
        expect(template.errors.full_messages).to eq(["Configuration must be a pull configuration"])
      end

      template.configuration = configuration
      expect(template).to be_valid
    end

    it "accepts only object-qualified properties in the badge, heading, subheading and highlight" do
      described_class::PROPERTY_SLOTS.each do |slot|
        template[slot] = "lifecyclestage"
        expect(template).to be_invalid
        expect(template.errors.full_messages).to eq(
          ["#{slot.to_s.humanize} is not a pulled property"],
        )
        template[slot] = "contact.lifecyclestage"
        expect(template).to be_valid
      end
    end

    it "accepts up to 5 distinct object-qualified tag properties" do
      template.tag_properties = ["jobtitle"]
      expect(template).to be_invalid
      template.tag_properties = [1]
      expect(template).to be_invalid
      template.tag_properties = "contact.jobtitle"
      expect(template).to be_invalid
      template.tag_properties = %w[contact.jobtitle contact.jobtitle]
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(
        ["Tag properties must be a list of pulled properties"],
      )

      template.tag_properties = (1..6).map { |index| "contact.property_#{index}" }
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(["Tag properties can have at most 5 properties"])

      template.tag_properties = %w[contact.jobtitle company.plan_tier]
      expect(template).to be_valid
    end

    it "accepts up to 4 detail rows, each with one distinct property and a label of at most 40 characters" do
      template.details = ["contact.jobtitle"]
      expect(template).to be_invalid
      template.details = [{ "property" => "jobtitle", "label" => "" }]
      expect(template).to be_invalid
      template.details = [{ "property" => "contact.jobtitle" }]
      expect(template).to be_invalid
      template.details = [{ "property" => "contact.jobtitle", "label" => "a" * 41 }]
      expect(template).to be_invalid
      template.details = [{ "property" => "contact.jobtitle", "label" => "", "icon" => "user" }]
      expect(template).to be_invalid
      template.details = [
        { "property" => "contact.jobtitle", "label" => "Role" },
        { "property" => "contact.jobtitle", "label" => "Title" },
      ]
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(
        ["Details must each have one pulled property and a label of at most 40 characters"],
      )

      template.details =
        (1..5).map { |index| { "property" => "contact.property_#{index}", "label" => "" } }
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(["Details can have at most 4 rows"])

      template.details = [
        { "property" => "contact.jobtitle", "label" => "a" * 40 },
        { property: "company.plan_tier", label: "" },
      ]
      expect(template).to be_valid
    end

    it "accepts up to 10 sections, each with a title of at most 60 characters and 1 to 20 distinct properties" do
      field = { "property" => "contact.jobtitle" }

      template.sections = ["Role"]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role" }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role", "fields" => [] }]
      expect(template).to be_invalid
      template.sections = [{ "fields" => [field] }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "a" * 61, "fields" => [field] }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role", "fields" => [{ "property" => "jobtitle" }] }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role", "fields" => [field.merge("label" => "Title")] }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role", "fields" => [field], "icon" => "user" }]
      expect(template).to be_invalid
      template.sections = [{ "title" => "Role", "fields" => [field, field] }]
      expect(template).to be_invalid
      template.sections = [
        {
          "title" => "Role",
          "fields" => (1..21).map { |index| { "property" => "contact.property_#{index}" } },
        },
      ]
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(
        [
          "Sections must each have a title of at most 60 characters and 1 to 20 different pulled properties",
        ],
      )

      template.sections =
        (1..11).map { |index| { "title" => "Section #{index}", "fields" => [field] } }
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(["Sections are limited to 10"])

      template.sections = [
        { "title" => "a" * 60, "fields" => [field, { "property" => "company.plan_tier" }] },
        { title: "", fields: [{ property: "contact.jobtitle" }] },
      ]
      expect(template).to be_valid
    end

    it "accepts only existing groups, listed once, other than everyone and anonymous users" do
      template.group_ids = [group.id, -1]
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(["Group ids must only name groups that exist"])

      template.group_ids = [Group::AUTO_GROUPS[:everyone]]
      expect(template).to be_invalid
      template.group_ids = [Group::AUTO_GROUPS[:anonymous_users]]
      expect(template).to be_invalid
      template.group_ids = [group.id, group.id]
      expect(template).to be_invalid

      template.group_ids = [group.id, Group::AUTO_GROUPS[:trust_level_1]]
      expect(template).to be_valid
    end

    it "keeps a stored group that was deleted but rejects adding an unknown group" do
      other = Fabricate(:group)
      template.update!(group_ids: [other.id])
      other.destroy!

      template.reload.name = "Renamed"
      expect(template).to be_valid
      template.group_ids = [other.id, group.id]
      expect(template).to be_valid
      template.group_ids = [other.id, other.id + 1000]
      expect(template).to be_invalid
    end

    it "rejects a property the pull does not keep, wherever it is used" do
      template.heading_property = "contact.city"
      expect(template).to be_invalid
      expect(template.errors.full_messages).to eq(
        [
          "contact.city is not pulled from the CRM. Add it to the pull or remove it from the template.",
        ],
      )

      template.heading_property = nil
      template.tag_properties = ["contact.city"]
      expect(template).to be_invalid

      template.tag_properties = []
      template.details = [{ "property" => "contact.city", "label" => "" }]
      expect(template).to be_invalid

      template.details = []
      template.sections = [{ "title" => "", "fields" => [{ "property" => "contact.city" }] }]
      expect(template).to be_invalid

      template.details = [{ "property" => "company.plan_tier", "label" => "" }]
      template.sections = [{ "title" => "", "fields" => [{ "property" => "company.plan_tier" }] }]
      expect(template).to be_valid
    end

    it "keeps stored properties the pull no longer keeps but rejects adding one" do
      template.update!(
        highlight_property: "contact.is_champion",
        tag_properties: ["contact.is_champion"],
        details: [{ "property" => "contact.is_champion", "label" => "" }],
        sections: [{ "title" => "Role", "fields" => [{ "property" => "contact.is_champion" }] }],
      )
      configuration.update!(
        mappings: configuration.mappings.reject { |mapping| mapping["source"] == "is_champion" },
      )

      template.reload.name = "Renamed"
      expect(template).to be_valid
      template.badge_property = "contact.is_champion"
      expect(template).to be_valid
      template.heading_property = "contact.city"
      expect(template).to be_invalid
    end
  end

  describe ".available_groups" do
    it "lists every group by name except everyone and anonymous users" do
      unsupported = [Group::AUTO_GROUPS[:everyone], Group::AUTO_GROUPS[:anonymous_users]]

      expect(described_class.available_groups).to eq(
        Group
          .order(:name)
          .reject { |listed| unsupported.include?(listed.id) }
          .map { |listed| { id: listed.id, name: listed.name } },
      )
    end
  end

  describe "#visible_to?" do
    it "shows a template with groups to their members only" do
      template.group_ids = [group.id]

      expect(template.visible_to?(member)).to eq(true)
      expect(template.visible_to?(user)).to eq(false)
      expect(template.visible_to?(admin)).to eq(false)
      expect(template.visible_to?(nil)).to eq(false)
    end

    it "shows a template without groups to admins only" do
      expect(template.visible_to?(admin)).to eq(true)
      expect(template.visible_to?(Fabricate(:moderator))).to eq(false)
      expect(template.visible_to?(member)).to eq(false)
      expect(template.visible_to?(nil)).to eq(false)
    end
  end

  describe "#property_ids" do
    it "lists each property the template shows once, slots first, then tags, details and sections" do
      template.assign_attributes(
        badge_property: "contact.lifecyclestage",
        highlight_property: "company.plan_tier",
        tag_properties: %w[contact.is_champion contact.lifecyclestage],
        details: [{ "property" => "contact.jobtitle", "label" => "Role" }],
        sections: [
          {
            "title" => "Account",
            "fields" => [{ "property" => "company.name" }, { "property" => "contact.jobtitle" }],
          },
        ],
      )

      expect(template.property_ids).to eq(
        %w[
          contact.lifecyclestage
          company.plan_tier
          contact.is_champion
          contact.jobtitle
          company.name
        ],
      )
    end
  end

  describe "#missing_properties" do
    it "lists the properties the template shows that the pull does not keep" do
      template.assign_attributes(
        badge_property: "contact.lifecyclestage",
        tag_properties: %w[company.plan_tier company.domain],
        details: [{ "property" => "contact.jobtitle", "label" => "" }],
        sections: [{ "title" => "", "fields" => [{ "property" => "contact.city" }] }],
      )

      expect(template.missing_properties([{ object: "company", name: "plan_tier" }])).to eq(
        %w[contact.lifecyclestage company.domain contact.jobtitle contact.city],
      )
    end
  end

  describe "#connection_changed?" do
    it "is true once the pull's account differs from the connected one" do
      expect(template.connection_changed?).to eq(false)

      configuration.update_columns(account: "99999")

      expect(template.connection_changed?).to eq(true)
    end
  end

  describe "#destroy" do
    it "keeps its segments and leaves them without a card" do
      template.save!
      segment = Fabricate(:crm_segment, configuration:, card_template: template)

      template.destroy!

      expect(segment.reload.card_template_id).to be_nil
    end
  end
end
