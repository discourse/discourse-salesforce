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
  let(:flair) { PageObjects::Components::CrmFlair.new(enterprise_post) }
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

  it "lets an admin edit a segment's removal and flair settings" do
    segment =
      Fabricate(:crm_segment, configuration:, name: "Enterprise customers", group_id: group.id)

    segments_page.visit.open_segment("Enterprise customers")

    expect(page).to have_current_path(
      "/admin/plugins/discourse-salesforce/segments/#{segment.id}/edit",
    )
    expect(segments_page).to have_standalone_page
    expect(segments_page).to have_no_save_bar

    segments_page
      .enable_removal
      .enable_flair
      .choose_flair_text("company.plan_tier")
      .choose_flair_property("Job title")
      .choose_flair_group(admins)
    expect(segments_page).to have_flair_preview("Plan tier")

    segments_page.save

    expect(segments_page).to have_segment("Enterprise customers")

    page.refresh
    segments_page.open_segment("Enterprise customers")

    expect(segments_page).to have_removal_enabled
    expect(segments_page).to have_flair_enabled
    expect(segments_page).to have_flair_text("company.plan_tier")
    expect(segments_page).to have_flair_property("Job title")
    expect(segments_page).to have_flair_group(admins)
  end

  context "when a segment has been evaluated" do
    before do
      Fabricate(
        :crm_segment,
        configuration:,
        name: "Enterprise customers",
        group_id: group.id,
        flair_enabled: true,
        flair_text_property: "company.plan_tier",
        flair_properties: %w[contact.jobtitle],
        flair_group_ids: [admins.id],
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

    it "shows its flair on a member's posts only to the groups allowed to see it" do
      topic_page.visit_topic(enterprise_post.topic)

      expect(flair).to have_text("Enterprise")

      flair.hover

      expect(flair).to have_property("Job title", "CTO")
      expect(flair).to have_crm_link(
        "Open in HubSpot",
        "https://app.hubspot.com/contacts/12345/record/0-1/500",
      )

      sign_in(business_user)
      topic_page.visit_topic(enterprise_post.topic)

      expect(topic_page).to have_post_number(enterprise_post.post_number)
      expect(flair).to have_no_flair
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
    Fabricate(:crm_segment, configuration:, name: "Churn risk", group_id: group.id)

    segments_page.visit
    expect(segments_page).to have_segment("Churn risk")

    segments_page.delete_segment("Churn risk")

    expect(segments_page).to have_no_segment("Churn risk")
  end
end
