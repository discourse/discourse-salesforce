# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe Hubspot::PropertiesController do
  include_context "with hubspot spec helper"

  fab!(:admin)

  before { SiteSetting.salesforce_enabled = true }

  describe "#topic_access" do
    it "distinguishes unavailable scope information from missing permissions" do
      sign_in(admin)
      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["error_type"]).to eq("invalid_response")
      expect(response.parsed_body).not_to have_key("permission_help")
    end

    it "reports invalid JSON as a provider error" do
      sign_in(admin)
      stub_request(
        :post,
        "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
      ).to_return(body: "<html>Unavailable</html>")
      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["error_type"]).to eq("invalid_response")
    end

    it "does not cache an incomplete pipeline response" do
      sign_in(admin)
      stub_request(
        :post,
        "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
      ).to_return(body: { hubId: 12_345, scopes: %w[tickets crm.objects.contacts.write] }.to_json)
      stub_request(:get, hubspot_url("pipelines/tickets")).to_return(
        body: { results: [{ id: "7" }] }.to_json,
      )
      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["error_type"]).to eq("invalid_response")
      stub_ticket_pipeline
      expect(Hubspot::Api.new.ticket_stage).to include(hs_pipeline: "7")
    end

    it "recognizes granular ticket permissions and reports only the missing scope on recheck" do
      sign_in(admin)
      stub_ticket_pipeline
      scopes = %w[crm.objects.contacts.write crm.objects.tickets.read crm.objects.tickets.write]
      stub_request(
        :post,
        "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
      ).to_return(
        { body: { hubId: 12_345, scopes: scopes - ["crm.objects.tickets.write"] }.to_json },
        { body: { hubId: 12_345, scopes: }.to_json },
      )

      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body.dig("permission_help", "requirements")).to eq(
        [{ "text" => "crm.objects.tickets.write", "code" => true }],
      )

      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:no_content)
    end

    it "checks the required scopes and the portal's ticket pipeline" do
      SiteSetting.salesforce_enabled = false
      sign_in(admin)
      stub_ticket_pipeline
      stub_request(
        :post,
        "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
      ).to_return(body: { hubId: 12_345, scopes: %w[tickets crm.objects.contacts.write] }.to_json)
      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:no_content)
      get "/salesforce/admin/hubspot/topic-access.json", params: { create_contact: true }
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body.dig("permission_help", "requirements")).to eq(
        [{ "text" => "crm.objects.contacts.read", "code" => true }],
      )
      stub_request(:get, hubspot_url("pipelines/tickets")).to_return(body: { results: [] }.to_json)
      get "/salesforce/admin/hubspot/topic-access.json"
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body["errors"]).to eq([I18n.t("hubspot.access.ticket_pipeline")])
    end
  end

  describe "#index" do
    it "lists the properties of the requested object, refreshing the cache on request, and reports HubSpot failures" do
      sign_in(admin)
      stub_hubspot_properties(%w[lifecyclestage hs_analytics_source jobtitle])
      stub_hubspot_properties(%w[name plan_tier], object: "company")

      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("properties").map { |field| field.fetch("name") }).to eq(
        %w[lifecyclestage jobtitle],
      )

      get "/salesforce/admin/hubspot/properties.json", params: { object: "company" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("properties").map { |field| field.fetch("name") }).to eq(
        %w[name plan_tier],
      )

      get "/salesforce/admin/hubspot/properties.json",
          params: {
            object: "contact",
            refresh: "true",
          }
      expect(a_request(:get, hubspot_url("properties/contacts"))).to have_been_made.twice

      stub_request(:get, hubspot_url("properties/contacts")).to_return(status: 401)
      get "/salesforce/admin/hubspot/properties.json",
          params: {
            object: "contact",
            refresh: "true",
          }
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body).to eq(
        "error_type" => "authentication",
        "errors" => [I18n.t("hubspot.error.connection.authentication")],
      )
    end

    it "serves pull fields with source types, push fields, Discourse sources and destinations for contacts from the same cached metadata" do
      SiteSetting.salesforce_enabled = false
      sign_in(admin)
      stub_request(:get, hubspot_url("properties/contacts")).to_return(
        body: {
          results: [
            { name: "email", label: "Email", type: "string" },
            { name: "firstname", label: "First name", type: "string" },
            { name: "calculated", label: "Calculated", type: "number", calculated: true },
          ],
        }.to_json,
      )
      stub_hubspot_properties(%w[name], object: "company")

      2.times { get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" } }

      expect(response).to have_http_status(:ok)
      expect(
        response.parsed_body["properties"].to_h { |field| [field["name"], field["source_type"]] },
      ).to eq("email" => "text", "firstname" => "text", "calculated" => "number")
      expect(response.parsed_body["fields"].map { |field| field["name"] }).to contain_exactly(
        "email",
        "firstname",
      )
      expect(response.parsed_body["custom_sources"]).to eq([])
      expect(response.parsed_body["destinations"].map { |field| field["id"] }).to eq(
        %w[name bio website],
      )
      expect(a_request(:get, hubspot_url("properties/contacts"))).to have_been_made.once

      get "/salesforce/admin/hubspot/properties.json", params: { object: "company" }
      expect(response.parsed_body.keys).to contain_exactly("properties", "access_warnings")
    end

    it "warns when company read access is revoked while properties are cached" do
      sign_in(admin)
      url = "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info"
      scope = "crm.objects.companies.read"
      stub_request(:post, url).to_return(
        { body: { hubId: 12_345, scopes: [scope] }.to_json },
        { body: { hubId: 12_345, scopes: [] }.to_json },
      )
      stub_hubspot_properties(%w[name], object: "company")
      path = "/salesforce/admin/hubspot/properties.json"
      get path, params: { object: "company" }
      expect(response.parsed_body.fetch("access_warnings")).to be_empty
      get path, params: { object: "company" }
      expect(response.parsed_body.fetch("access_warnings")).to eq(
        [I18n.t("hubspot.access.missing", scopes: scope)],
      )
      expect(a_request(:get, hubspot_url("properties/companies"))).to have_been_made.once
    end

    it "rechecks contact scopes for the selected direction even with cached properties" do
      sign_in(admin)
      url = "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info"
      info = { hubId: 12_345, scopes: %w[crm.objects.contacts.read] }
      stub_request(:post, url).to_return(body: info.to_json)
      get "/salesforce/admin/hubspot/properties.json",
          params: {
            object: "contact",
            direction: "inbound",
          }
      expect(response.parsed_body.fetch("access_warnings")).to be_empty
      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" }
      expect(response.parsed_body.fetch("access_warnings")).to eq(
        [I18n.t("hubspot.access.missing", scopes: "crm.objects.contacts.write")],
      )
      info[:scopes] << "crm.objects.contacts.write"
      stub_request(:post, url).to_return(body: info.to_json)
      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact", refresh: true }
      expect(response.parsed_body.fetch("access_warnings")).to be_empty
    end

    it "names missing contact scopes even when HubSpot denies the properties request" do
      sign_in(admin)
      stub_request(
        :post,
        "https://api.hubapi.com/oauth/v2/private-apps/get/access-token-info",
      ).to_return(body: { hubId: 12_345, scopes: [] }.to_json)
      stub_request(:get, hubspot_url("properties/contacts")).to_return(status: 403)
      get "/salesforce/admin/hubspot/properties.json",
          params: {
            object: "contact",
            direction: "inbound",
          }
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body).to include(
        "errors" => [I18n.t("hubspot.access.contact_fields_unavailable")],
        "permission_help" => {
          "guidance" => I18n.t("hubspot.access.grant_scopes"),
          "requirements" => [{ "text" => "crm.objects.contacts.read", "code" => true }],
        },
        "skip_error_prefix" => true,
      )
      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" }
      expect(response.parsed_body.dig("permission_help", "requirements").pluck("text")).to eq(
        %w[crm.objects.contacts.read crm.objects.contacts.write],
      )
    end

    it "requires a known object" do
      sign_in(admin)

      get "/salesforce/admin/hubspot/properties.json"
      expect(response).to have_http_status(:bad_request)

      get "/salesforce/admin/hubspot/properties.json", params: { object: "deal" }
      expect(response).to have_http_status(:bad_request)
      expect(a_request(:any, /api.hubapi.com/)).not_to have_been_made
    end

    it "is unavailable while the provider or the configurations feature is disabled" do
      sign_in(admin)
      stub_hubspot_properties(%w[lifecyclestage])

      SiteSetting.hubspot_enabled = false
      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" }
      expect(response).to have_http_status(:not_found)

      SiteSetting.hubspot_enabled = true
      SiteSetting.enable_guided_sync_configuration = false
      get "/salesforce/admin/hubspot/properties.json", params: { object: "contact" }
      expect(response).to have_http_status(:not_found)
    end
  end
end
