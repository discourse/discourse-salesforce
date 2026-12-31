# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "CRM configuration pages" do
  include_context "with hubspot spec helper"

  fab!(:admin)

  let(:configurations_page) { PageObjects::Pages::SalesforceConfigurations.new }
  let(:dialog) { PageObjects::Components::Dialog.new }
  let(:base_path) { "/admin/plugins/discourse-salesforce/data-sync" }

  before do
    stub_hubspot_properties(%w[email firstname lastname website lifecyclestage jobtitle])
    stub_hubspot_properties(%w[name domain], object: "company")
    sign_in(admin)
  end

  it "lets an admin create a pull on its own page" do
    configurations_page.visit.start_pull

    expect(page).to have_current_path("#{base_path}/users-pull/new")
    expect(configurations_page).to have_standalone_page
    expect(configurations_page).to have_save_bar(cancel: "Cancel", save: "Create and pull")

    page.refresh

    expect(configurations_page).to have_standalone_page
    expect(configurations_page).to have_pull_object("HubSpot - Contacts")

    configurations_page.save

    expect(page).to have_current_path(base_path)
    expect(configurations_page).to have_configuration("Pull HubSpot contacts")
  end

  it "lets an admin leave a new pull, confirming only once they have entered something" do
    configurations_page.visit.start_pull
    expect(configurations_page).to have_pull_object("HubSpot - Contacts")
    configurations_page.cancel

    expect(page).to have_current_path(base_path)
    expect(configurations_page).to have_list

    configurations_page.start_pull.choose_schedule("weekly").cancel

    expect(dialog).to have_content("It has not been created yet. What you entered will be lost.")
    dialog.click_danger

    expect(page).to have_current_path(base_path)
    expect(configurations_page).to have_list
  end

  it "lets an admin edit a saved pull, offering to save only once it has changes" do
    pull = Fabricate(:hubspot_sync_configuration, name: "Import contacts")

    configurations_page.visit.open_configuration("Import contacts")

    expect(page).to have_current_path("#{base_path}/users-pull/#{pull.id}/edit")
    expect(configurations_page).to have_standalone_page
    expect(configurations_page).to have_no_save_bar

    page.refresh

    expect(configurations_page).to have_configuration_name("Import contacts")
    expect(configurations_page).to have_no_save_bar

    configurations_page.choose_schedule("weekly")

    expect(configurations_page).to have_save_bar(cancel: "Discard changes", save: "Save sync")

    configurations_page.cancel

    expect(dialog).to have_content("Your unsaved changes will be lost.")
    dialog.click_danger

    expect(page).to have_current_path(base_path)

    configurations_page.open_configuration("Import contacts")
    expect(configurations_page).to have_schedule("daily")

    configurations_page.choose_schedule("weekly").go_back

    expect(dialog).to have_content("You didn't submit your changes!")
    dialog.click_yes

    expect(page).to have_current_path(base_path)

    configurations_page.open_configuration("Import contacts").choose_schedule("weekly").save

    expect(page).to have_current_path(base_path)

    configurations_page.open_configuration("Import contacts")

    expect(configurations_page).to have_schedule("weekly")
  end

  it "warns that deleting a pull also deletes its segments and card templates" do
    pull = Fabricate(:hubspot_sync_configuration, name: "Import contacts")
    Fabricate(:crm_segment, configuration: pull)
    Fabricate(:crm_card_template, configuration: pull)

    configurations_page.visit.delete_configuration("Import contacts")

    expect(dialog).to have_content("Its 1 segment is deleted too.")
    expect(dialog).to have_content("Its 1 contact template is deleted too.")

    dialog.click_danger

    expect(configurations_page).to have_no_configuration("Import contacts")
  end

  it "lets an admin start and edit a configuration that sends users" do
    push =
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "12345",
        object: "contact",
        name: "Send members",
        mappings: [{ "source" => "website", "destination" => "website", "policy" => "overwrite" }],
        groups: [Fabricate(:group)],
      )

    configurations_page.visit.start_sending_users

    expect(page).to have_current_path("#{base_path}/users-push/new")
    expect(configurations_page).to have_standalone_page
    expect(configurations_page).to have_save_bar(cancel: "Cancel", save: "Create and send")

    configurations_page.cancel.open_configuration("Send members")

    expect(page).to have_current_path("#{base_path}/users-push/#{push.id}/edit")
    expect(configurations_page).to have_standalone_page
    expect(configurations_page).to have_no_save_bar

    configurations_page.choose_schedule("weekly").save

    expect(page).to have_current_path(base_path)

    configurations_page.open_configuration("Send members")

    expect(configurations_page).to have_schedule("weekly")
  end

  it "shows an admin the configuration their browser history returns to" do
    contacts = Fabricate(:hubspot_sync_configuration, name: "Import contacts")
    Fabricate(:hubspot_company_pull, name: "Pull HubSpot companies")

    configurations_page.visit.open_configuration("Import contacts")
    expect(configurations_page).to have_configuration_name("Import contacts")
    configurations_page.go_back.open_configuration("Pull HubSpot companies")
    expect(configurations_page).to have_configuration_name("Pull HubSpot companies")

    configurations_page.return_through_history(2)

    expect(page).to have_current_path("#{base_path}/users-pull/#{contacts.id}/edit")
    expect(configurations_page).to have_configuration_name("Import contacts")
    expect(configurations_page).to have_pull_object("HubSpot - Contacts")
  end

  it "tells an admin a configuration stopped syncing once the CRM connection changes" do
    pull = Fabricate(:hubspot_sync_configuration, account: "previous-portal")

    configurations_page.visit

    expect(configurations_page).to have_connection_changed_flag(pull)

    configurations_page.open_configuration(pull.name)

    expect(configurations_page).to have_connection_changed_notice
  end

  it "takes an admin to the list when the page they open has no configuration" do
    pull = Fabricate(:hubspot_sync_configuration)

    configurations_page.visit_users_push_page_for(pull)

    expect(page).to have_current_path(base_path)
    expect(configurations_page).to have_list
  end
end
