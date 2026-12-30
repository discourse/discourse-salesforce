# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "Manage CRM card templates" do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:viewers) { Fabricate(:group, name: "account-managers") }
  fab!(:enterprise_user) { Fabricate(:verified_user, username: "ada") }
  fab!(:business_user) { Fabricate(:verified_user, username: "grace") }

  let(:segments_page) { PageObjects::Pages::CrmSegments.new }
  let(:templates_page) { PageObjects::Pages::CrmCardTemplates.new }
  let(:preview) { templates_page.preview }

  let!(:configuration) do
    Fabricate(
      :hubspot_sync_configuration,
      mappings: [
        { "id" => 1, "object" => "contact", "source" => "jobtitle" },
        { "id" => 2, "object" => "contact", "source" => "lifecyclestage" },
        { "id" => 3, "object" => "contact", "source" => "is_champion" },
        { "id" => 4, "object" => "company", "source" => "name" },
        { "id" => 5, "object" => "company", "source" => "plan_tier" },
        { "id" => 6, "object" => "company", "source" => "industry" },
        { "id" => 7, "object" => "company", "source" => "seats" },
      ],
      property_metadata: {
        "contact" => {
          "jobtitle" => {
            "label" => "Job title",
            "type" => "string",
          },
          "lifecyclestage" => {
            "label" => "Lifecycle stage",
            "type" => "picklist",
            "options" => {
              "customer" => "Customer",
            },
          },
          "is_champion" => {
            "label" => "Champion",
            "type" => "boolean",
          },
        },
        "company" => {
          "name" => {
            "label" => "Company name",
            "type" => "string",
          },
          "plan_tier" => {
            "label" => "Plan tier",
            "type" => "picklist",
            "options" => {
              "enterprise" => "Enterprise",
              "business" => "Business",
            },
          },
          "industry" => {
            "label" => "Industry",
            "type" => "string",
          },
          "seats" => {
            "label" => "Seats",
            "type" => "number",
          },
        },
      },
    )
  end

  before do
    stub_hubspot_properties(%w[jobtitle])
    stub_hubspot_properties(%w[plan_tier], object: "company")
    Fabricate(
      :crm_record,
      object: "company",
      external_id: "acme",
      data: {
        "name" => "Acme",
        "plan_tier" => "enterprise",
        "industry" => "Manufacturing",
        "seats" => "250",
      },
    )
    Fabricate(
      :crm_record,
      object: "company",
      external_id: "initech",
      data: {
        "name" => "Initech",
        "plan_tier" => "business",
        "industry" => "Software",
        "seats" => "40",
      },
    )
    link(enterprise_user, "500", company: "acme", jobtitle: "CTO", champion: "true")
    link(business_user, "501", company: "initech", jobtitle: "Engineer", champion: "false")
    sign_in(admin)
  end

  def link(user, external_id, company:, jobtitle:, champion:)
    Fabricate(
      :crm_record,
      external_id:,
      company_external_id: company,
      data: {
        "jobtitle" => jobtitle,
        "lifecyclestage" => "customer",
        "is_champion" => champion,
      },
    )
    DiscourseCrm::RecordLink.link_many!(
      [
        {
          provider: "hubspot",
          account: "12345",
          object: "contact",
          direction: "inbound",
          user_id: user.id,
          external_id:,
        },
      ],
    )
  end

  it "lets an admin build a template with a live preview and find it in the list" do
    segments_page.visit
    templates_page.open_tab

    expect(page).to have_current_path("/admin/plugins/discourse-salesforce/card-templates")
    expect(templates_page).to have_notice("You don’t have any contact templates yet.")

    templates_page.add_template

    expect(page).to have_current_path("/admin/plugins/discourse-salesforce/card-templates/new")
    expect(templates_page).to have_data_sources(configuration)
    expect(templates_page).to have_slot_choices(
      "highlight",
      "Contact: Job title",
      "Contact: Lifecycle stage",
      "Contact: Champion",
      "Company: Plan tier",
    )
    expect(templates_page).to have_no_slot_choice("badge", "Contact: Champion")
    expect(preview).to have_sample(enterprise_user)
    expect(preview).to have_no_badge
    expect(preview.card).to have_placeholders

    templates_page
      .fill_name("Enterprise card")
      .choose_group(viewers)
      .choose_slot("badge", "company.plan_tier")
      .choose_slot("heading", "company.name")
      .choose_slot("subheading", "contact.jobtitle")
      .choose_slot("highlight", "contact.is_champion")
      .add_tag("Company: Industry")
      .add_detail("Company: Seats")
      .add_detail("Contact: Lifecycle stage")
      .add_section("Account", "company.industry", "company.seats")
      .add_section("Role", "contact.jobtitle", "contact.is_champion")
      .move_section_down(0)

    expect(preview).to have_badge("Enterprise")
    expect(preview.card).to have_heading("Acme")
    expect(preview.card).to have_subheading("CTO")
    expect(preview.card).to have_highlight("Champion")
    expect(preview.card).to have_card_tag("Manufacturing")
    expect(preview.card).to have_detail("Seats", "250")
    expect(preview.card).to have_detail("Lifecycle stage", "Customer")

    preview.choose_sample(business_user)

    expect(preview).to have_badge("Business")
    expect(preview.card).to have_heading("Initech")
    expect(preview.card).to have_no_highlight

    preview.open_full_details

    expect(preview.details).to have_heading("Initech")
    expect(preview.details).to have_section("Role", "Job title" => "Engineer", "Champion" => "No")
    expect(preview.details).to have_section("Account", "Industry" => "Software", "Seats" => "40")

    templates_page.save

    expect(templates_page).to have_template(
      "Enterprise card",
      source: configuration,
      groups: [viewers.name],
    )

    page.refresh
    templates_page.open_template("Enterprise card")

    expect(templates_page).to have_name("Enterprise card")
    expect(templates_page).to have_groups(viewers)
    expect(templates_page).to have_slot("badge", "company.plan_tier")
    expect(templates_page).to have_slot("heading", "company.name")
    expect(templates_page).to have_slot("subheading", "contact.jobtitle")
    expect(templates_page).to have_slot("highlight", "contact.is_champion")
    expect(templates_page).to have_tags("company.industry")
    expect(templates_page).to have_details("company.seats", "contact.lifecyclestage")
    expect(templates_page).to have_section(0, "Role", "contact.jobtitle", "contact.is_champion")
    expect(templates_page).to have_section(1, "Account", "company.industry", "company.seats")

    templates_page.remove_section_field(0, 1).remove_section(1).save
    templates_page.open_template("Enterprise card")

    expect(templates_page).to have_sections(1)
    expect(templates_page).to have_section(0, "Role", "contact.jobtitle")
  end

  it "asks for the required fields and stops at the tag and detail limits" do
    templates_page.visit.add_template.save

    expect(templates_page).to have_field_error("name", "Required")
    expect(templates_page).to have_field_error("group_ids", "Required")
    expect(templates_page).to have_field_error("badge", "Required")
    expect(templates_page).to have_field_error("heading", "Required")

    templates_page.fill_name("a" * 61).save
    expect(templates_page).to have_field_error("name", "Must be at most 60 characters")

    templates_page
      .fill_name("Enterprise card")
      .choose_group(viewers)
      .choose_slot("badge", "company.plan_tier")
      .choose_slot("heading", "company.name")
      .add_tag("Contact: Job title")
      .add_tag("Contact: Lifecycle stage")
      .add_tag("Contact: Champion")
      .add_tag("Company: Company name")
      .add_tag("Company: Plan tier")
    expect(templates_page).to have_tag_limit

    templates_page
      .add_detail("Company: Seats")
      .add_detail("Company: Company name")
      .add_detail("Company: Industry")
      .add_detail("Contact: Job title")
    expect(templates_page).to have_detail_limit

    templates_page.add_section("a" * 61).save
    expect(templates_page).to have_section_field_error(0, 0, "Required")
    expect(templates_page).to have_section_title_error(0, "Must be at most 60 characters")

    templates_page.fill_section_title(0, "").choose_section_field(0, 0, "company.name").save
    expect(templates_page).to have_template("Enterprise card")

    templates_page.open_template("Enterprise card")
    expect(templates_page).to have_section(0, "", "company.name")
  end

  it "stops a section at one field per property and the template at 10 sections" do
    templates_page.visit.add_template.add_section("Account", "company.name", "company.industry")

    expect(templates_page).to have_no_section_field_choice(0, 0, "Company: Industry")
    expect(templates_page).to have_no_section_field_choice(0, 1, "Company: Company name")

    templates_page.add_section_fields(
      0,
      "company.plan_tier",
      "company.seats",
      "contact.jobtitle",
      "contact.lifecyclestage",
      "contact.is_champion",
    )
    expect(templates_page).to have_no_add_field_button(0)

    templates_page.add_blank_sections(9)
    expect(templates_page).to have_sections(10)
    expect(templates_page).to have_no_add_section_button
  end

  it "lets an admin repair, rename and delete a template a segment uses" do
    template =
      Fabricate(
        :crm_card_template,
        configuration:,
        name: "Customer card",
        badge_property: "company.plan_tier",
        heading_property: "company.name",
        highlight_property: "contact.is_champion",
        tag_properties: %w[contact.is_champion company.industry],
        details: [
          { "property" => "contact.is_champion", "label" => "" },
          { "property" => "contact.jobtitle", "label" => "" },
        ],
        sections: [
          {
            "title" => "Role",
            "fields" => [
              { "property" => "contact.is_champion" },
              { "property" => "contact.jobtitle" },
            ],
          },
        ],
        group_ids: [viewers.id],
      )
    Fabricate(:crm_segment, configuration:, name: "Enterprise customers", card_template: template)

    templates_page.visit
    expect(templates_page).to have_template("Customer card", groups: [viewers.name])

    configuration.update!(
      mappings: configuration.mappings.reject { |mapping| mapping["source"] == "is_champion" },
    )
    templates_page.visit
    expect(templates_page).to have_template_warning("Customer card", "is_champion")

    templates_page.open_template("Customer card")

    expect(page).to have_current_path(
      "/admin/plugins/discourse-salesforce/card-templates/#{template.id}/edit",
    )
    expect(templates_page).to have_data_source_locked
    expect(templates_page).to have_missing_property_warning("is_champion")
    expect(templates_page).to have_missing_slot("highlight", "is_champion")
    expect(templates_page).to have_missing_tag("is_champion")
    expect(templates_page).to have_tags("contact.is_champion", "company.industry")
    expect(templates_page).to have_missing_detail("is_champion")
    expect(templates_page).to have_missing_section_field(0, 0, "is_champion")
    expect(preview).to have_badge("Enterprise")
    expect(preview.card).to have_no_highlight
    expect(preview.card).to have_details("Job title")

    templates_page.fill_name("Key <b>accounts</b>").save
    expect(templates_page).to have_template_warning("Key <b>accounts</b>", "is_champion")

    templates_page.open_template("Key <b>accounts</b>")
    expect(templates_page).to have_missing_property_warning("is_champion")

    templates_page
      .clear_slot("highlight")
      .remove_tag("contact.is_champion")
      .remove_detail("contact.is_champion")
      .remove_section_field(0, 0)
    expect(templates_page).to have_no_missing_property_warning

    templates_page.save
    expect(templates_page).to have_template("Key <b>accounts</b>")

    page.refresh
    templates_page.open_template("Key <b>accounts</b>")

    expect(templates_page).to have_no_missing_property_warning
    expect(templates_page).to have_details("contact.jobtitle")
    expect(templates_page).to have_section(0, "Role", "contact.jobtitle")

    templates_page.fill_name("Top accounts").cancel
    expect(templates_page).to have_unsaved_changes_prompt

    templates_page.confirm_leaving
    expect(templates_page).to have_template("Key <b>accounts</b>")

    templates_page.delete_template("Key <b>accounts</b>")
    expect(templates_page).to have_delete_prompt(
      "Delete “Key <b>accounts</b>”? 1 segment uses it and will stop showing a badge and card.",
    )

    templates_page.confirm_delete

    expect(templates_page).to have_no_template("Key <b>accounts</b>")
    expect(templates_page).to have_notice("You don’t have any contact templates yet.")
  end

  it "offers each pull as a data source and previews an example contact for a pull without linked users" do
    SiteSetting.salesforce_instance_url = "https://example.salesforce.com"
    salesforce = Fabricate(:salesforce_pull_configuration)

    templates_page.visit.add_template
    expect(templates_page).to have_data_sources(configuration, salesforce)

    templates_page.choose_slot("heading", "company.name").choose_data_source(salesforce)

    expect(templates_page).to have_no_slot("heading")
    expect(preview).to have_example_contact

    templates_page.choose_slot("heading", "Contact.Title")

    expect(preview.card).to have_heading("Title")
  end

  it "asks for a CRM pull before templates can be created" do
    configuration.destroy!

    templates_page.visit

    expect(templates_page).to have_notice("Set up a sync that pulls users first.")
    expect(templates_page).to have_no_add_template_button

    templates_page.open_configurations

    expect(page).to have_current_path("/admin/plugins/discourse-salesforce/configurations")
  end
end
