# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "Define CRM segments" do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:group) { Fabricate(:group, name: "enterprise-customers") }
  fab!(:enterprise_user) { Fabricate(:verified_user, username: "ada") }
  fab!(:business_user) { Fabricate(:verified_user, username: "grace") }
  fab!(:enterprise_post) { Fabricate(:post, user: enterprise_user) }

  let(:segments_page) { PageObjects::Pages::CrmSegments.new }
  let(:group_members_page) { PageObjects::Pages::GroupMembers.new }
  let(:topic_page) { PageObjects::Pages::Topic.new }
  let(:badge) { PageObjects::Components::CrmBadge.new(enterprise_post) }
  let(:admins) { Group.find(Group::AUTO_GROUPS[:admins]) }

  let!(:configuration) do
    Fabricate(
      :hubspot_sync_configuration,
      mappings: [{ "id" => 1, "object" => "contact", "source" => "jobtitle" }],
      property_metadata: {
        "contact" => {
          "jobtitle" => {
            "label" => "Job title",
            "options" => {
            },
          },
        },
        "company" => {
          "plan_tier" => {
            "label" => "Plan tier",
            "options" => {
            },
          },
        },
      },
    )
  end
  let!(:company_pull) do
    Fabricate(
      :hubspot_company_pull,
      mappings: [{ "id" => 1, "object" => "company", "source" => "plan_tier" }],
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
        "plan_tier" => "Enterprise",
      },
    )
    Fabricate(
      :crm_record,
      object: "company",
      external_id: "initech",
      data: {
        "plan_tier" => "Business",
      },
    )
    {
      enterprise_user => "acme",
      business_user => "initech",
    }.each_with_index do |(user, company), index|
      Fabricate(
        :crm_record,
        external_id: "50#{index}",
        company_external_id: company,
        data: {
          "jobtitle" => "CTO",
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
            external_id: "50#{index}",
          },
        ],
      )
    end
    sign_in(admin)
  end

  it "lets an admin define a segment, see who it matches and pick a group for it" do
    segments_page.visit.define_segment

    expect(page).to have_current_path("/admin/plugins/discourse-salesforce/segments/new")
    expect(segments_page).to have_standalone_page
    expect(segments_page).to have_save_bar(cancel: "Cancel", save: "Create segment")
    expect(segments_page).to have_no_configuration_selector

    segments_page
      .fill_name("Partners")
      .choose_match("any")
      .choose_property(0, "company.plan_tier")
      .choose_operator(0, "contains")
      .fill_value(0, "enterprise")
    expect(segments_page).to have_preview("Matches 1 of 2 users")

    expect(segments_page).to have_no_removal_option
    segments_page.choose_group(group).enable_removal.clear_group
    expect(segments_page).to have_no_removal_option
    segments_page.choose_group(group).submit_with_enter

    expect(segments_page).to have_segment("Partners", status: "pending")

    page.refresh

    expect(segments_page).to have_segment("Partners", status: "pending")

    segments_page.open_segment("Partners")

    expect(segments_page).to have_condition_value(0, "enterprise")
    expect(segments_page).to have_match("any")
    expect(segments_page).to have_group(group)
    expect(segments_page).to have_removal_disabled
  end

  it "shows the pull selector when multiple user pulls are available" do
    SiteSetting.salesforce_instance_url = "https://example.salesforce.com"
    salesforce = Fabricate(:salesforce_pull_configuration)
    segments_page.visit.define_segment

    expect(page).to have_select("configuration_id", options: [configuration.name, salesforce.name])
  end

  it "lets an admin edit a segment's removal setting and pick its card template" do
    template =
      Fabricate(
        :crm_card_template,
        configuration:,
        name: "Customer card",
        badge_property: "company.plan_tier",
        heading_property: "contact.jobtitle",
      )
    segment =
      Fabricate(:crm_segment, configuration:, name: "Enterprise customers", group_id: group.id)

    segments_page.visit.open_segment("Enterprise customers")

    expect(page).to have_current_path(
      "/admin/plugins/discourse-salesforce/segments/#{segment.id}/edit",
    )
    expect(segments_page).to have_standalone_page
    expect(segments_page).to have_no_save_bar

    segments_page.enable_removal.enable_card
    expect(segments_page).to have_card_template_choices(template)
    expect(segments_page).to have_manage_templates_link

    segments_page.save
    expect(segments_page).to have_error("Choose a contact template or turn off the badge and card.")

    segments_page.choose_card_template(template)
    expect(segments_page.card_preview).to have_sample(enterprise_user)
    expect(segments_page.card_preview).to have_badge("Enterprise")
    expect(segments_page.card_preview.card).to have_heading("CTO")
    expect(segments_page.card_preview.card).to have_no_details_button

    segments_page.save

    expect(segments_page).to have_segment("Enterprise customers")

    page.refresh
    segments_page.open_segment("Enterprise customers")

    expect(segments_page).to have_removal_enabled
    expect(segments_page).to have_card_enabled
    expect(segments_page).to have_card_template(template)
  end

  context "when a segment has been evaluated" do
    before do
      Fabricate(
        :crm_segment,
        configuration:,
        name: "Enterprise customers",
        group_id: group.id,
        card_template:
          Fabricate(
            :crm_card_template,
            configuration:,
            badge_property: "company.plan_tier",
            details: [{ "property" => "contact.jobtitle", "label" => "" }],
            sections: [
              {
                "title" => "Account",
                "fields" => [
                  { "property" => "company.plan_tier" },
                  { "property" => "contact.jobtitle" },
                ],
              },
            ],
            group_ids: [admins.id],
          ),
      )
      Jobs::DiscourseCrm::EvaluateSegments.new.execute(configuration_id: configuration.id)
    end

    it "shows an admin that it synced and lists the matched users in its group" do
      segments_page.visit

      expect(segments_page).to have_segment("Enterprise customers", status: "synced")

      group_members_page.visit(group)

      expect(group_members_page).to have_member(enterprise_user)
      expect(group_members_page).to have_no_member(business_user)
    end

    it "shows its badge and card on a member's posts only to the groups allowed to see them" do
      topic_page.visit_topic(enterprise_post.topic)

      expect(badge).to have_text("Enterprise")

      badge.hover

      expect(badge.card).to have_detail("Job title", "CTO")
      expect(badge.card).to have_crm_link(
        "Open in HubSpot",
        "https://app.hubspot.com/contacts/12345/record/0-1/500",
      )
      expect(badge.card).to have_details_button

      badge.close_card

      expect(badge).to have_no_card

      badge.press(:enter)

      expect(badge.card).to have_detail("Job title", "CTO")

      badge.close_card

      expect(badge).to have_no_card
      expect(badge).to have_focus

      sign_in(business_user)
      topic_page.visit_topic(enterprise_post.topic)

      expect(topic_page).to have_post_number(enterprise_post.post_number)
      expect(badge).to have_no_badge
    end

    it "opens the member's full details from the card with the sections of the template" do
      DiscourseCrm::Record.where(external_id: "500").update_all(pulled_at: 2.hours.ago)
      topic_page.visit_topic(enterprise_post.topic)

      badge.hover.card.view_details

      expect(badge).to have_no_card
      expect(badge.panel.details).to have_section(
        "Account",
        "Plan tier" => "Enterprise",
        "Job title" => "CTO",
      )
      expect(badge.panel).to have_synced("Synced 2 hours ago")
      expect(badge.panel).to have_crm_link(
        "Open in HubSpot",
        "https://app.hubspot.com/contacts/12345/record/0-1/500",
      )

      badge.panel.close

      expect(badge.panel).to be_closed
    end

    it "leaves the full details button out of the card for a template without sections" do
      DiscourseCrm::CardTemplate.update_all(sections: [])
      topic_page.visit_topic(enterprise_post.topic)

      badge.hover

      expect(badge.card).to have_detail("Job title", "CTO")
      expect(badge.card).to have_no_details_button
    end
  end

  it "tells an admin a segment stopped syncing once the CRM connection changes" do
    Fabricate(:crm_segment, configuration:, name: "Churn risk", group_id: group.id)
    configuration.update!(account: "previous-portal")

    segments_page.visit

    expect(segments_page).to have_segment("Churn risk", status: "connection_changed")

    segments_page.open_segment("Churn risk")

    expect(segments_page).to have_connection_changed_notice
  end

  it "sends an admin to data sync when there is no pull to build segments from" do
    DiscourseCrm::SyncConfiguration.destroy_all

    segments_page.visit

    expect(segments_page).to have_pull_required_notice

    segments_page.open_data_sync

    expect(page).to have_current_path("/admin/plugins/discourse-salesforce/data-sync")
  end

  it "lets an admin delete a segment from the list" do
    Fabricate(:crm_segment, configuration:, name: "Churn <b>risk</b>", group_id: group.id)

    segments_page.visit
    expect(segments_page).to have_segment("Churn <b>risk</b>")

    segments_page.delete_segment("Churn <b>risk</b>")
    expect(segments_page).to have_delete_prompt("Churn <b>risk</b> will be removed.")

    segments_page.confirm_delete

    expect(segments_page).to have_no_segment("Churn <b>risk</b>")
  end
end
