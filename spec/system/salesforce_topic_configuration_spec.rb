# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "Salesforce topic configuration" do
  include_context "with salesforce spec helper"

  fab!(:admin)

  %w[users-push users-pull topics-push].each do |configuration|
    context "with the #{configuration} editor" do
      let(:api_response_body) do
        {
          access_token:,
          instance_url:,
          id: "https://login.salesforce.com/id/00D000000000001AAA/005000000000001AAA",
        }.to_json
      end

      it "opens the integration user in a separate tab and preserves unsaved changes" do
        SiteSetting.enable_guided_sync_configuration = true
        SiteSetting.salesforce_leads_enabled = true
        %w[Case Contact Lead].each do |object|
          stub_request(:get, "#{api_path}/#{object}/describe").to_return(status: 404, body: "[]")
        end
        sign_in(admin)
        visit "/admin/plugins/discourse-salesforce/configurations/#{configuration}/new"
        editor = page.current_window
        field = configuration == "topics-push" ? "create_contact" : "backfill"
        checkbox = find(%([data-name="#{field}"] input), visible: :all)
        original_value = checkbox.checked?
        find(%([data-name="#{field}"] label)).click
        link = find_link(I18n.t("salesforce.access.open_integration_user"))
        expect(link[:href]).to include(
          "lightning/setup/ManageUsers/page?address=%2F005000000000001AAA",
        )
        setup = window_opened_by { link.click }
        within_window(editor) do
          expect(page).to have_current_path(
            "/admin/plugins/discourse-salesforce/configurations/#{configuration}/new",
          )
          expect(checkbox.checked?).to eq(!original_value)
        end
        setup.close
      end
    end
  end

  it "opens new and saved topic configurations on their own pages" do
    SiteSetting.enable_guided_sync_configuration = true
    configuration =
      Fabricate(
        :sync_configuration,
        name: "Support cases",
        kind: "topics",
        object: "Case",
        mappings: [],
        category_ids: [Fabricate(:category).id],
      )
    {
      "Case" => %w[CaseNumber Status Subject Description ContactId Origin],
      "CaseComment" => %w[ParentId CommentBody IsPublished],
    }.each do |object, fields|
      stub_request(:get, "#{api_path}/#{object}/describe").to_return(
        body: {
          queryable: true,
          createable: true,
          fields: fields.map { |name| { name:, createable: true } },
        }.to_json,
      )
    end
    sign_in(admin)
    configurations = PageObjects::Pages::SalesforceConfigurations.new
    base = "/admin/plugins/discourse-salesforce/configurations"

    configurations.visit.start_new("posts", "[data-test-sync-posts]")
    expect(page).to have_current_path("#{base}/topics-push/new")
    expect(configurations).to have_standalone_page
    expect(configurations).to have_save_bar(cancel: "Cancel", save: "Create configuration")

    configurations.cancel.open_configuration(configuration.name)
    expect(page).to have_current_path("#{base}/topics-push/#{configuration.id}/edit")
    page.refresh
    expect(configurations).to have_configuration_name(configuration.name)
    expect(configurations).to have_no_save_bar
    configurations.choose_schedule("weekly").save
    expect(page).to have_current_path(base)
    expect(configuration.reload.schedule).to eq("weekly")
  end

  it "aligns the permission notice with the form on desktop and mobile" do
    SiteSetting.enable_guided_sync_configuration = true
    %w[Case CaseComment].each do |object|
      stub_request(:get, "#{api_path}/#{object}/describe").to_return(body: { fields: [] }.to_json)
    end
    sign_in(admin)
    visit "/admin/plugins/discourse-salesforce/configurations/topics-push/new"
    banner = find(".crm-field-load-error__notice")
    section = first(".crm-topic-sync-configuration__section")
    chooser = find(".category-selector")
    [1440, 375].each do |width|
      page.current_window.resize_to(width, 900)
      expect(banner.evaluate_script("this.offsetWidth")).to eq(
        section.evaluate_script("this.offsetWidth"),
      )
      expect(
        banner.evaluate_script("this.getBoundingClientRect().right <= window.innerWidth"),
      ).to be(true)
      chooser.find("summary").click
      expect(
        chooser.find(".select-kit-body").evaluate_script(
          "this.getBoundingClientRect().right <= window.innerWidth",
        ),
      ).to be(true)
      chooser.find("summary").click
    end
  end
end
