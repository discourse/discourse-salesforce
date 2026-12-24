# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "Guided sync configurations" do
  fab!(:admin)
  fab!(:user)
  fab!(:sync_group) { Fabricate(:group, name: "community-members") }

  before do
    SiteSetting.salesforce_enabled = true
    SiteSetting.enable_guided_sync_configuration = true
  end

  describe "disabled experimental feature" do
    it "hides the page and blocks all configuration endpoints without changing stored data" do
      sign_in(admin)
      record = Fabricate(:sync_configuration, name: "Saved configuration")
      SiteSetting.enable_guided_sync_configuration = false

      get "/admin/plugins/discourse-salesforce/configurations"
      expect(response).to have_http_status(:not_found)
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response).to have_http_status(:not_found)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: {
               name: "New",
             },
           }
      expect(response).to have_http_status(:not_found)
      put "/salesforce/admin/guided-sync/configurations/#{record.id}.json",
          params: {
            configuration: {
              name: "Changed",
            },
          }
      expect(response).to have_http_status(:not_found)
      delete "/salesforce/admin/guided-sync/configurations/#{record.id}.json"
      expect(response).to have_http_status(:not_found)
      expect(DiscourseCrm::SyncConfiguration.pluck(:id, :name)).to eq(
        [[record.id, "Saved configuration"]],
      )
    end
  end

  describe "admin access" do
    include_context "with salesforce spec helper"

    before do
      %w[Lead Contact].each do |object|
        stub_request(:get, "#{api_path}/#{object}/describe").to_return(
          body: {
            fields:
              %w[Email FirstName LastName Company].map do |name|
                { name: name, type: "string", createable: true, updateable: true }
              end,
          }.to_json,
        )
      end
    end

    let(:configuration) do
      {
        provider: "salesforce",
        direction: "outbound",
        kind: "users",
        name: "Lead sync",
        object: "Lead",
        group_ids: [sync_group.id],
        schedule: "daily",
        backfill: true,
        mappings: [
          { id: 1, source: "last", destination: "LastName", policy: "keep" },
          { id: 2, source: "static", value: "Unknown", destination: "Company", policy: "keep" },
        ],
      }
    end

    it "rejects non-admin configuration reads and writes" do
      sign_in(admin)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      record = response.parsed_body.fetch("configuration")
      sign_in(user)
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response).to have_http_status(:forbidden)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:forbidden)
      put "/salesforce/admin/guided-sync/configurations/#{record.fetch("id")}.json",
          params: {
            configuration: configuration.merge(name: "Changed"),
          },
          as: :json
      expect(response).to have_http_status(:forbidden)
      delete "/salesforce/admin/guided-sync/configurations/#{record.fetch("id")}.json"
      expect(response).to have_http_status(:forbidden)
      expect(DiscourseCrm::SyncConfiguration.pluck(:id, :name)).to eq(
        [[record.fetch("id"), "Lead sync"]],
      )
    end
  end
end
