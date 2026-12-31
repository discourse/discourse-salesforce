# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::Card do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:viewers, :group)
  fab!(:viewer) { Fabricate(:user, groups: [viewers]) }
  fab!(:outsider, :user)
  fab!(:lead_user, :verified_user)
  fab!(:customer_user, :verified_user)

  let!(:configuration) do
    Fabricate(
      :hubspot_sync_configuration,
      mappings: [
        { "id" => 1, "object" => "contact", "source" => "lifecyclestage" },
        { "id" => 2, "object" => "contact", "source" => "jobtitle" },
        { "id" => 3, "object" => "contact", "source" => "is_champion" },
        { "id" => 4, "object" => "company", "source" => "name" },
        { "id" => 5, "object" => "company", "source" => "plan_tier" },
        { "id" => 6, "object" => "company", "source" => "has_support" },
      ],
      property_metadata: {
        "contact" => {
          "lifecyclestage" => {
            "label" => "Lifecycle stage",
            "options" => {
              "lead" => "Lead",
            },
            "type" => "picklist",
          },
          "jobtitle" => {
            "label" => "Job title",
            "options" => {
            },
            "type" => "text",
          },
          "is_champion" => {
            "label" => "Champion",
            "options" => {
              "true" => "Yes",
              "false" => "No",
            },
            "type" => "boolean",
          },
        },
        "company" => {
          "name" => {
            "label" => "Company name",
            "options" => {
            },
            "type" => "text",
          },
          "plan_tier" => {
            "label" => "Plan tier",
            "options" => {
              "enterprise" => "Enterprise plan",
            },
            "type" => "picklist",
          },
          "has_support" => {
            "label" => "Premium support",
            "options" => {
              "true" => "Yes",
              "false" => "No",
            },
            "type" => "boolean",
          },
        },
      },
    )
  end
  let!(:template) do
    Fabricate(
      :crm_card_template,
      configuration:,
      badge_property: "contact.lifecyclestage",
      heading_property: "company.name",
      subheading_property: "contact.jobtitle",
      highlight_property: "company.plan_tier",
      tag_properties: %w[contact.is_champion contact.lifecyclestage],
      details: [
        { "property" => "company.has_support", "label" => "" },
        { "property" => "contact.jobtitle", "label" => "Role" },
      ],
      group_ids: [viewers.id],
    )
  end
  let!(:segment) do
    Fabricate(:crm_segment, configuration:, name: "Enterprise", card_template: template)
  end
  let!(:company) do
    Fabricate(
      :crm_record,
      object: "company",
      external_id: "acme",
      data: {
        "name" => "Acme",
        "plan_tier" => "enterprise",
        "has_support" => "true",
      },
    )
  end
  let!(:lead_record) do
    link(lead_user, "501", "lifecyclestage" => "lead", "jobtitle" => "", "is_champion" => "true")
  end
  let!(:customer_record) do
    link(
      customer_user,
      "502",
      "lifecyclestage" => "customer",
      "jobtitle" => "CTO",
      "is_champion" => "false",
    )
  end

  before do
    segment.members.create!(user: lead_user)
    segment.members.create!(user: customer_user)
  end

  def link(user, external_id, data)
    Fabricate(:crm_record_link, user_id: user.id, external_id:)
    Fabricate(:crm_record, external_id:, company_external_id: "acme", data:)
  end

  def cards(user, user_ids = [lead_user.id, customer_user.id])
    described_class.for_users(user_ids, guardian: user&.guardian || Guardian.new)
  end

  describe ".for_users" do
    it "builds a card for members of the segments whose template the viewer may see" do
      expect(cards(viewer)).to eq(
        lead_user.id => {
          provider: "hubspot",
          icon: "fab-hubspot",
          url: "https://app.hubspot.com/contacts/12345/record/0-1/501",
          badge: "Lead",
          heading: "Acme",
          subheading: nil,
          highlight: "Enterprise plan",
          tags: %w[Champion Lead],
          details: [{ label: "Premium support", value: "Yes" }],
          has_sections: false,
        },
        customer_user.id => {
          provider: "hubspot",
          icon: "fab-hubspot",
          url: "https://app.hubspot.com/contacts/12345/record/0-1/502",
          badge: "customer",
          heading: "Acme",
          subheading: "CTO",
          highlight: "Enterprise plan",
          tags: ["customer"],
          details: [{ label: "Premium support", value: "Yes" }, { label: "Role", value: "CTO" }],
          has_sections: false,
        },
      )
    end

    it "shows nothing to viewers outside the template groups, anonymous viewers and non-members" do
      expect(cards(outsider)).to be_empty
      expect(cards(nil)).to be_empty
      expect(cards(viewer, [outsider.id])).to be_empty
    end

    it "shows a template without groups to admins only" do
      template.update!(group_ids: [])

      expect(cards(admin).keys).to contain_exactly(lead_user.id, customer_user.id)
      expect(cards(Fabricate(:moderator))).to be_empty
      expect(cards(viewer)).to be_empty
      expect(cards(nil)).to be_empty
    end

    it "shows a template whose only group was deleted to nobody" do
      viewers.destroy!

      expect(cards(viewer.reload)).to be_empty
      expect(cards(admin)).to be_empty
      expect(cards(nil)).to be_empty
    end

    it "honours automatic groups" do
      template.update!(group_ids: [Group::AUTO_GROUPS[:trust_level_0]])
      Group.user_trust_level_change!(outsider.id, outsider.trust_level)

      expect(cards(outsider).keys).to contain_exactly(lead_user.id, customer_user.id)
    end

    it "shows nothing for a segment without a card template" do
      segment.update!(card_template: nil)

      expect(cards(viewer)).to be_empty
    end

    it "shows nothing for a segment whose card template no longer exists" do
      DiscourseCrm::CardTemplate.where(id: template.id).delete_all

      expect(cards(viewer)).to be_empty
    end

    it "shows nothing while guided sync is disabled" do
      SiteSetting.enable_guided_sync_configuration = false

      expect(cards(viewer)).to be_empty
    end

    it "leaves out properties the pull no longer keeps" do
      configuration.update!(
        mappings: [{ "id" => 5, "object" => "company", "source" => "plan_tier" }],
      )

      expect(cards(viewer)[customer_user.id]).to include(
        badge: "Enterprise",
        heading: nil,
        subheading: nil,
        highlight: "Enterprise plan",
        tags: [],
        details: [],
      )
    end

    it "clears the card of an anonymized user" do
      UserAnonymizer.make_anonymous(lead_user, admin)

      expect(cards(viewer).keys).to eq([customer_user.id])
      expect(DiscourseCrm::RecordLink.where(user_id: lead_user.id)).to be_empty
    end

    it "uses the lowest segment a user belongs to" do
      other_template =
        Fabricate(:crm_card_template, configuration:, name: "Plain", group_ids: [viewers.id])
      other =
        Fabricate(:crm_segment, configuration:, name: "Everyone", card_template: other_template)
      other.members.create!(user: lead_user)

      expect(cards(viewer)[lead_user.id]).to include(badge: "Lead", heading: "Acme")

      segment.destroy!

      expect(cards(viewer)[lead_user.id]).to include(badge: "Everyone", heading: nil)
    end

    it "skips segments of a configuration that is no longer active" do
      configuration.update_columns(account: "99999")

      expect(cards(viewer)).to be_empty
    end

    it "falls back to the segment name for the badge without a badge property or value" do
      template.update!(badge_property: nil)
      expect(cards(viewer)[lead_user.id][:badge]).to eq("Enterprise")

      template.update!(badge_property: "contact.jobtitle")
      expect(cards(viewer)[lead_user.id][:badge]).to eq("Enterprise")
      expect(cards(viewer)[customer_user.id][:badge]).to eq("CTO")
    end

    it "prefers the record that matches the segment when a user has several" do
      link(lead_user, "503", "lifecyclestage" => "customer", "jobtitle" => "VP")
      segment.update!(
        conditions: {
          "all" => [
            {
              "id" => 1,
              "object" => "contact",
              "property" => "lifecyclestage",
              "operator" => "equals",
              "value" => "customer",
            },
          ],
        },
      )

      expect(cards(viewer)[lead_user.id]).to include(
        url: "https://app.hubspot.com/contacts/12345/record/0-1/503",
        badge: "customer",
        subheading: "VP",
      )
    end

    it "uses a user's first record when none matches the segment" do
      segment.update!(
        conditions: {
          "all" => [
            {
              "id" => 1,
              "object" => "contact",
              "property" => "lifecyclestage",
              "operator" => "equals",
              "value" => "subscriber",
            },
          ],
        },
      )

      expect(cards(viewer)[lead_user.id]).to include(
        url: "https://app.hubspot.com/contacts/12345/record/0-1/501",
        badge: "Lead",
      )
    end

    it "builds no card for a member whose record was removed" do
      lead_record.destroy!

      expect(cards(viewer).keys).to eq([customer_user.id])
    end
  end

  describe ".details_for" do
    before do
      template.update!(
        sections: [
          {
            "title" => "Account",
            "fields" => [
              { "property" => "company.name" },
              { "property" => "company.plan_tier" },
              { "property" => "company.has_support" },
            ],
          },
          {
            "title" => "",
            "fields" => [
              { "property" => "contact.jobtitle" },
              { "property" => "contact.is_champion" },
            ],
          },
        ],
      )
    end

    def details(user, user_id)
      described_class.details_for(user_id, guardian: user&.guardian || Guardian.new)
    end

    it "gives the template's sections with the member's values and when the record was last pulled" do
      customer_record.update!(pulled_at: Time.utc(2026, 12, 29, 10))

      expect(details(viewer, customer_user.id)).to eq(
        sections: [
          {
            title: "Account",
            fields: [
              { label: "Company name", value: "Acme" },
              { label: "Plan tier", value: "Enterprise plan" },
              { label: "Premium support", value: "Yes" },
            ],
          },
          {
            title: "",
            fields: [{ label: "Job title", value: "CTO" }, { label: "Champion", value: "No" }],
          },
        ],
        synced_at: Time.utc(2026, 12, 29, 10),
      )
    end

    it "leaves out fields without a value, properties that are no longer pulled and sections left empty" do
      customer_record.update!(company_external_id: nil, data: { "jobtitle" => "CTO" })
      configuration.update!(
        mappings: configuration.mappings.reject { |mapping| mapping["source"] == "jobtitle" },
      )

      expect(details(viewer, customer_user.id)[:sections]).to eq([])
    end

    it "gives nothing to viewers who cannot see the card and for users without one" do
      expect(details(outsider, customer_user.id)).to be_nil
      expect(details(nil, customer_user.id)).to be_nil
      expect(details(viewer, outsider.id)).to be_nil
    end
  end

  describe "#build" do
    def card
      described_class.new(configuration).build(template, customer_record.reload)
    end

    it "flags sections only when the record has a value for one of their fields" do
      template.update!(
        sections: [{ "title" => "Role", "fields" => [{ "property" => "contact.jobtitle" }] }],
      )
      expect(card[:has_sections]).to eq(true)

      customer_record.update!(data: customer_record.data.merge("jobtitle" => ""))
      expect(card[:has_sections]).to eq(false)
    end

    it "leaves the badge empty without a badge property" do
      template.update!(badge_property: nil)

      expect(card[:badge]).to be_nil
    end

    it "shows a boolean highlight as the property's label only when it is true" do
      template.update!(highlight_property: "company.has_support")
      expect(card[:highlight]).to eq("Premium support")

      company.update!(data: company.data.merge("has_support" => "false"))
      expect(card[:highlight]).to be_nil
    end

    it "lists boolean tags by their label only when they are true" do
      template.update!(tag_properties: %w[contact.is_champion company.has_support])

      expect(card[:tags]).to eq(["Premium support"])
    end

    it "shows a boolean detail as yes or no and leaves it out when the record has no value" do
      template.update!(
        details: [
          { "property" => "contact.is_champion", "label" => "Advocate" },
          { "property" => "company.has_support", "label" => "" },
        ],
      )
      expect(card[:details]).to eq(
        [{ label: "Advocate", value: "No" }, { label: "Premium support", value: "Yes" }],
      )

      customer_record.update!(data: { "is_champion" => true })
      company.update!(data: { "has_support" => false })
      expect(card[:details]).to eq(
        [{ label: "Advocate", value: "Yes" }, { label: "Premium support", value: "No" }],
      )

      customer_record.update!(data: { "is_champion" => "" })
      company.update!(data: { "name" => "Acme" })
      expect(card[:details]).to be_empty
    end

    it "labels details with the custom label, falling back to the property's label" do
      template.update!(
        details: [
          { "property" => "contact.jobtitle", "label" => "Role" },
          { "property" => "company.plan_tier", "label" => "" },
        ],
      )

      expect(card[:details]).to eq(
        [{ label: "Role", value: "CTO" }, { label: "Plan tier", value: "Enterprise plan" }],
      )
    end

    it "leaves company properties out for a record without a company" do
      customer_record.update!(company_external_id: nil)

      expect(card).to include(
        heading: nil,
        subheading: "CTO",
        highlight: nil,
        details: [{ label: "Role", value: "CTO" }],
      )
    end
  end

  describe "#values" do
    it "gives the text a card slot shows for each pulled property" do
      expect(described_class.new(configuration).values(customer_record.reload)).to eq(
        "contact.lifecyclestage" => "customer",
        "contact.jobtitle" => "CTO",
        "company.name" => "Acme",
        "company.plan_tier" => "Enterprise plan",
        "company.has_support" => "Premium support",
      )
    end

    it "gives each property's label without a record" do
      expect(described_class.new(configuration).values(nil)).to eq(
        "contact.lifecyclestage" => "Lifecycle stage",
        "contact.jobtitle" => "Job title",
        "contact.is_champion" => "Champion",
        "company.name" => "Company name",
        "company.plan_tier" => "Plan tier",
        "company.has_support" => "Premium support",
      )
    end
  end

  describe "#detail_values" do
    it "gives the value a detail row shows for each pulled property" do
      expect(described_class.new(configuration).detail_values(customer_record.reload)).to eq(
        "contact.lifecyclestage" => "customer",
        "contact.jobtitle" => "CTO",
        "contact.is_champion" => "No",
        "company.name" => "Acme",
        "company.plan_tier" => "Enterprise plan",
        "company.has_support" => "Yes",
      )
    end

    it "gives an example value for each property the pull still keeps without a record" do
      configuration.update!(
        mappings: [{ "id" => 1, "object" => "contact", "source" => "lifecyclestage" }],
      )

      expect(described_class.new(configuration).detail_values(nil)).to eq(
        "contact.lifecyclestage" => "Example value",
      )
    end
  end
end
