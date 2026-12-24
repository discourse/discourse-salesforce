# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe Salesforce::FieldsController do
  fab!(:admin)
  fab!(:user)

  before do
    SiteSetting.salesforce_enabled = true
    SiteSetting.enable_guided_sync_configuration = true
  end

  def describe_topic_object(object, fields, **permissions)
    stub_request(:get, "#{api_path}/#{object}/describe").to_return(
      body: {
        queryable: true,
        createable: true,
        updateable: false,
        fields: fields.map { |name| { name: name, createable: true } },
        **permissions,
      }.to_json,
    )
  end

  def stub_conversion_access
    describe_topic_object(
      "Contact",
      %w[Id Email LastName FirstName LeadSource Description],
      updateable: true,
    )
    describe_topic_object("Lead", %w[Id Email IsConverted], updateable: true)
    %w[Account Opportunity].each { |object| describe_topic_object(object, [], updateable: true) }
    stub_request(:get, query_path).with(
      query: {
        q: "SELECT MasterLabel FROM LeadStatus WHERE IsConverted = true ORDER BY SortOrder LIMIT 1",
      },
    ).to_return(body: { records: [{ MasterLabel: "Converted" }] }.to_json)
    stub_request(:get, query_path).with(
      query: {
        q: "SELECT PermissionsConvertLeads FROM UserPermissionAccess LIMIT 1",
      },
    )
  end

  describe "#topic_access" do
    include_context "with salesforce spec helper"
    let(:path) { "/salesforce/admin/guided-sync/topic-access.json" }

    before do
      sign_in(admin)
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
    end

    it "accepts Case creation, status refresh, and replies without Contact creation or Case editing rights" do
      get path
      expect(response).to have_http_status(:no_content)
      expect(a_request(:get, "#{api_path}/Contact/describe")).not_to have_been_made
    end

    context "when Salesforce identifies the integration user" do
      let(:user_id) { "005000000000001AAA" }
      let(:api_response_body) do
        {
          access_token:,
          instance_url:,
          id: "https://login.salesforce.com/id/00D000000000001AAA/#{user_id}",
        }.to_json
      end

      it "links to the authenticated user’s Setup page even when reusing the token" do
        get path
        stub_request(:get, "#{api_path}/Case/describe").to_return(status: 404, body: "[]")
        get path
        expect(response.parsed_body.dig("permission_help", "settings_link")).to eq(
          "url" =>
            "#{instance_url}lightning/setup/ManageUsers/page?address=%2F#{user_id}%3Fnoredirect%3D1%26isUserEntityOverride%3D1",
          "label" => I18n.t("salesforce.access.open_integration_user"),
        )
      end
    end

    it "reports Case permissions first and checks reply access once Case access is available" do
      describe_topic_object(
        "Case",
        %w[CaseNumber Status Subject Description ContactId Origin],
        createable: false,
      )
      stub_request(:get, "#{api_path}/CaseComment/describe").to_return(status: 404, body: "[]")
      get path
      expect(response).to have_http_status(:bad_gateway)
      expect(
        response.parsed_body.fetch("permission_help").fetch("requirements").pluck("text"),
      ).to contain_exactly(I18n.t("salesforce.access.createable", object_name: "Case"))
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      get path
      expect(response).to have_http_status(:bad_gateway)
      expect(
        response.parsed_body.fetch("permission_help").fetch("requirements").pluck("text"),
      ).to contain_exactly(I18n.t("salesforce.access.case_comments"))
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      get path
      expect(response).to have_http_status(:no_content)
    end

    it "checks Convert Leads and the required object rights only when conversion is requested" do
      permission = stub_conversion_access
      permission
        .to_return(body: { records: [{ PermissionsConvertLeads: false }] }.to_json)
        .then
        .to_return(body: { records: [{ PermissionsConvertLeads: true }] }.to_json)
      get path, params: { create_contact: true }
      expect(permission).not_to have_been_requested
      get path, params: { create_contact: true, convert_lead: true }
      expect(response).to have_http_status(:bad_gateway)
      expect(
        response.parsed_body.fetch("permission_help").fetch("requirements").pluck("text"),
      ).to eq([I18n.t("salesforce.access.convert_leads")])
      get path, params: { create_contact: true, convert_lead: true }
      expect(response).to have_http_status(:no_content)
    end

    it "explains why conversion requires access to Opportunities" do
      stub_conversion_access.to_return(
        body: { records: [{ PermissionsConvertLeads: true }] }.to_json,
      )
      describe_topic_object("Opportunity", [], createable: false, updateable: false)
      get path, params: { create_contact: true, convert_lead: true }
      expect(
        response.parsed_body.fetch("permission_help").fetch("requirements").pluck("text"),
      ).to eq([I18n.t("salesforce.access.conversion_opportunities")])
    end

    it "checks the Contact payload when automatic Contact creation is selected" do
      describe_topic_object("Contact", %w[Id Email LastName FirstName LeadSource])
      get path, params: { create_contact: true }
      expect(
        response.parsed_body.fetch("permission_help").fetch("requirements").pluck("text"),
      ).to contain_exactly(
        I18n.t("salesforce.access.create_fields", object_name: "Contact", fields: "Description"),
      )
    end
  end

  describe "#index" do
    context "with Contact metadata" do
      include_context "with salesforce spec helper"

      before do
        stub_request(:get, "#{api_path}/Contact/describe").to_return(
          body: { queryable: true, fields: [{ name: "Id" }, { name: "Email" }] }.to_json,
        )
      end

      it "checks object and matching field access for the selected direction" do
        sign_in(admin)
        description = {
          queryable: true,
          createable: true,
          updateable: false,
          fields:
            %w[Id Email IsDeleted SystemModstamp].map { |name| { name: name, createable: false } },
        }
        stub_request(:get, "#{api_path}/Contact/describe").to_return(body: description.to_json)

        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Contact" }
        expect(response.parsed_body.fetch("access_warnings")).to contain_exactly(
          I18n.t("salesforce.access.updateable", object_name: "Contact"),
          I18n.t("salesforce.access.create_email", object_name: "Contact"),
        )
        get "/salesforce/admin/guided-sync/fields.json",
            params: {
              object: "Contact",
              direction: "inbound",
            }
        expect(response.parsed_body.fetch("access_warnings")).to be_empty
        description[:fields].reject! { |field| field[:name] == "Email" }
        stub_request(:get, "#{api_path}/Contact/describe").to_return(body: description.to_json)
        get "/salesforce/admin/guided-sync/fields.json",
            params: {
              object: "Contact",
              direction: "inbound",
              refresh: true,
            }
        expect(response.parsed_body.fetch("access_warnings")).to eq(
          [I18n.t("salesforce.access.read_fields", object_name: "Contact", fields: "Email")],
        )
      end

      it "warns when Email is readable but cannot be used to find matching records" do
        sign_in(admin)
        stub_request(:get, "#{api_path}/Contact/describe").to_return(
          body: {
            queryable: true,
            fields: [{ name: "Id" }, { name: "Email", filterable: false }],
          }.to_json,
        )
        path = "/salesforce/admin/guided-sync/fields.json"
        %w[inbound outbound].each do |direction|
          get path, params: { object: "Contact", direction: }
          expect(response.parsed_body.fetch("access_warnings")).to include(
            I18n.t("salesforce.access.filter_email", object_name: "Contact"),
          )
        end
        stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: [] }.to_json)
        get path, params: { object: "Lead" }
        expect(response.parsed_body.fetch("access_warnings")).to include(
          I18n.t("salesforce.access.contact_lookup"),
        )
      end

      it "warns when a Lead push cannot look up existing Contacts" do
        sign_in(admin)
        stub_request(:get, "#{api_path}/Lead/describe").to_return(
          body: {
            queryable: true,
            createable: true,
            updateable: true,
            fields:
              %w[Id Email IsDeleted IsConverted ConvertedContactId].map do |name|
                { name: name, createable: true }
              end,
          }.to_json,
        )
        stub_request(:get, "#{api_path}/Contact/describe").to_return(status: 403)
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.fetch("access_warnings")).to eq(
          [I18n.t("salesforce.access.contact_lookup")],
        )
      end

      it "loads writable fields for the selected object" do
        custom_field = Fabricate(:user_field, name: "Job title")
        sign_in(admin)
        %w[Lead Contact].each do |object|
          field = {
            name: "#{object}_Detail__c",
            label: "Detail",
            type: "string",
            custom: true,
            createable: true,
            updateable: true,
          }
          stub_request(:get, "#{api_path}/#{object}/describe").to_return(
            body: {
              fields: [
                field,
                { name: "Id", createable: false, updateable: false },
                { name: "Formula__c", calculated: true, createable: true },
              ],
            }.to_json,
          )
          get "/salesforce/admin/guided-sync/fields.json", params: { object: object }
          expect(response).to have_http_status(:ok)
          expect(response.parsed_body.fetch("fields")).to eq([field.stringify_keys])
          expect(response.parsed_body.fetch("custom_sources")).to include(
            "id" => "user_field_#{custom_field.id}",
            "name" => "Job title",
            "type" => "text",
          )
        end
      end

      it "lists admin user fields as sources, but no other custom fields" do
        sign_in(admin)
        stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: [] }.to_json)
        admin_field = Fabricate(:user_field)
        UserCustomField.create!(user_id: admin.id, name: "account_tier", value: "gold")
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response.parsed_body.fetch("custom_sources").map { |source| source["id"] }).to eq(
          ["user_field_#{admin_field.id}"],
        )
      end

      {
        "REQUEST_LIMIT_EXCEEDED" => "rate_limit",
        "API_DISABLED_FOR_ORG" => "api_disabled",
      }.each do |code, category|
        %w[Lead Contact].each do |object|
          it "reports #{code} when the #{object} describe fails during Lead push setup" do
            sign_in(admin)
            stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: [] }.to_json)
            stub_request(:get, "#{api_path}/#{object}/describe").to_return(
              status: 403,
              body: [{ errorCode: code }].to_json,
            )

            get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }

            expect(response).to have_http_status(:bad_gateway)
            expect(response.parsed_body).to eq(
              "error_type" => category,
              "errors" => [I18n.t("salesforce.error.connection.#{category}")],
            )
          end
        end
      end

      it "returns a safe error when Salesforce is unavailable" do
        sign_in(admin)
        stub_request(:get, "#{api_path}/Lead/describe").to_return(
          status: 503,
          body: "private upstream details",
        )
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response).to have_http_status(:bad_gateway)
        expect(response.parsed_body.fetch("errors")).to eq(
          [I18n.t("salesforce.error.connection.temporary")],
        )
      end

      it "explains the required permissions when the selected object's fields are inaccessible" do
        sign_in(admin)
        [
          ["Contact", "inbound", 404, "NOT_FOUND"],
          ["Lead", "outbound", 403, "INSUFFICIENT_ACCESS_OR_READONLY"],
          ["Lead", "inbound", 400, "INVALID_TYPE"],
        ].each do |object, direction, status, code|
          stub_request(:get, "#{api_path}/#{object}/describe").to_return(
            status: status,
            body: [{ errorCode: code, message: "upstream details" }].to_json,
          )
          get "/salesforce/admin/guided-sync/fields.json", params: { object:, direction: }
          expect(response).to have_http_status(:bad_gateway)
          required_fields =
            (
              if direction == "inbound"
                %w[pull_object pull_fields]
              else
                %w[push_object push_email push_fields]
              end
            )
          expect(response.parsed_body).to eq(
            "error_type" => "permissions",
            "permission_help" => {
              "guidance" =>
                I18n.t("salesforce.access.object_settings", object_name: object.pluralize),
              "settings_link" => {
                "url" => "#{instance_url}lightning/setup/PermSets/home",
                "label" => I18n.t("salesforce.access.open_permission_sets"),
              },
              "requirements" =>
                required_fields.map { |key| { "text" => I18n.t("salesforce.access.#{key}") } },
            },
            "skip_error_prefix" => true,
            "errors" => [I18n.t("salesforce.access.fields_unavailable", object_name: object)],
          )
        end
      end

      it "distinguishes authentication, invalid response, rate limit and network failures" do
        sign_in(admin)
        {
          400 => "invalid_response",
          401 => "authentication",
          429 => "rate_limit",
        }.each do |status, category|
          stub_request(:get, "#{api_path}/Lead/describe").to_return(
            status: status,
            body: "private upstream details",
          )
          get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
          expect(response.parsed_body).to eq(
            "error_type" => category,
            "errors" => [I18n.t("salesforce.error.connection.#{category}")],
          )
        end
        stub_request(:get, "#{api_path}/Lead/describe").to_timeout
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response.parsed_body["error_type"]).to eq("temporary")
      end

      it "restricts metadata requests to admins, the feature flag, and supported objects" do
        sign_in(admin)
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Account" }
        expect(response).to have_http_status(:bad_request)
        SiteSetting.enable_guided_sync_configuration = false
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response).to have_http_status(:not_found)
        SiteSetting.enable_guided_sync_configuration = true
        sign_in(user)
        get "/salesforce/admin/guided-sync/fields.json", params: { object: "Lead" }
        expect(response).to have_http_status(:forbidden)
        expect(a_request(:get, %r{/sobjects/})).not_to have_been_made
      end
    end

    context "with readable fields for a pull" do
      include_context "with salesforce spec helper"

      let(:fields) do
        [
          { name: "Name", label: "Full Name", type: "string" },
          { name: "FirstName", label: "First Name", type: "string" },
          { name: "Title", label: "Title", type: "string" },
          { name: "Birthdate", label: "Birthdate", type: "date" },
          { name: "MailingAddress", label: "Mailing Address", type: "address" },
        ]
      end

      before do
        sign_in(admin)
        stub_request(:get, "#{api_path}/Contact/describe").to_return(
          body: { fields: fields }.to_json,
        )
      end

      it "serves readable fields and Discourse destinations for pulls" do
        get "/salesforce/admin/guided-sync/fields.json",
            params: {
              object: "Contact",
              direction: "inbound",
            }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["fields"].map { |field| field["name"] }).to eq(
          %w[Name FirstName Title Birthdate],
        )
        expect(
          response.parsed_body["fields"].to_h { |field| [field["name"], field["source_type"]] },
        ).to include("Title" => "text", "Birthdate" => "date")
        expect(
          response.parsed_body["destinations"].find { |field| field["id"] == "name" },
        ).to include("accepts" => %w[text number])
        expect(response.parsed_body["destinations"].map { |field| field["id"] }).to include(
          "name",
          "bio",
        )
      end
    end
  end
end
