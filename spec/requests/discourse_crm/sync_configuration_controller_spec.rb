# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::SyncConfigurationController do
  fab!(:admin)
  fab!(:user)
  fab!(:sync_group) { Fabricate(:group, name: "community-members") }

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

  describe "#index" do
    it "renders the admin application when opening configurations directly" do
      sign_in(admin)

      get "/admin/plugins/discourse-salesforce/configurations"

      expect(response).to have_http_status(:ok)
      expect(response.headers["X-Discourse-Route"]).to eq("discourse_crm/sync_configuration/index")
      get "/admin/plugins/discourse-salesforce/configurations"
      expect(response).to have_http_status(:ok)
      expect(response.headers["X-Discourse-Route"]).to eq("discourse_crm/sync_configuration/index")
    end

    it "renders the admin application when opening a new or edit page directly" do
      sign_in(admin)

      %w[users-push users-pull topics-push segments].each do |type|
        get "/admin/plugins/discourse-salesforce/configurations/#{type}/new"
        expect(response).to have_http_status(:ok)

        get "/admin/plugins/discourse-salesforce/configurations/#{type}/1/edit"
        expect(response).to have_http_status(:ok)
      end
    end

    it "renders the admin application when opening a card templates page directly" do
      sign_in(admin)

      %w[card-templates card-templates/new card-templates/1/edit].each do |page|
        get "/admin/plugins/discourse-salesforce/#{page}"
        expect(response).to have_http_status(:ok)
      end
    end

    it "rejects non-admin users" do
      sign_in(user)

      get "/admin/plugins/discourse-salesforce/configurations"
      expect(response).to have_http_status(:not_found)

      get "/admin/plugins/discourse-salesforce/configurations/users-pull/new"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "#pull_fields" do
    it "returns a structured connection error when the provider times out" do
      sign_in(admin)
      Salesforce::SyncProvider.stubs(:credentials?).returns(true)
      Salesforce::InboundUsersFlow.stubs(:pull_fields).raises(
        Faraday::TimeoutError,
        "upstream details",
      )

      get "/salesforce/admin/guided-sync/providers/salesforce/pull-fields.json",
          params: {
            object: "Contact",
          }

      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body).to eq(
        "errors" => [I18n.t("salesforce.error.connection.temporary")],
        "error_type" => "temporary",
      )
    end

    it "returns permission guidance from an extension provider" do
      sign_in(admin)
      flow = stub(direction: "inbound", objects: ["person"])
      provider = stub(enabled?: true, credentials?: true, flows: [flow])
      DiscourseCrm::ProviderRegistry.stubs(:definitions).returns("example" => provider)
      flow.expects(:pull_fields).raises(
        DiscourseCrm::PermissionError.new(
          "Access denied.",
          guidance: "Ask the administrator for access.",
        ),
      )

      get "/salesforce/admin/guided-sync/providers/example/pull-fields.json",
          params: {
            object: "person",
          }

      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body).to include(
        "errors" => ["Access denied."],
        "error_type" => "permissions",
        "permission_help" => {
          "guidance" => "Ask the administrator for access.",
          "requirements" => [],
        },
      )
    end

    it "returns HubSpot company fields through the shared endpoint" do
      sign_in(admin)
      SiteSetting.hubspot_enabled = true
      Hubspot::SyncProvider.stubs(:credentials?).returns(true)
      fields = [{ name: "domain", source_type: "text" }]
      Hubspot::InboundUsersFlow.expects(:pull_fields).with("company", refresh: true).returns(fields)

      get "/salesforce/admin/guided-sync/providers/hubspot/pull-fields.json",
          params: {
            object: "company",
            refresh: "true",
          }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("fields")).to eq(fields.as_json)
    end

    it "serves the registered flow's field metadata only to admins" do
      path = "/salesforce/admin/guided-sync/providers/salesforce/pull-fields.json"
      sign_in(user)
      get path, params: { object: "Contact" }
      expect(response).to have_http_status(:forbidden)

      sign_in(admin)
      Salesforce::SyncProvider.stubs(:credentials?).returns(true)
      fields = [{ name: "Name", source_type: "text" }]
      Salesforce::InboundUsersFlow
        .expects(:pull_fields)
        .with("Contact", refresh: true)
        .returns(fields)
      get path, params: { object: "Contact", refresh: "true" }
      expect(response.parsed_body.fetch("fields")).to eq(fields.as_json)
      expect(response.parsed_body.fetch("destinations")).to be_present

      get path, params: { object: "unknown" }
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "credential status" do
    it "reports existing plugin credential presence without exposing secrets or verifying access" do
      sign_in(admin)
      SiteSetting.salesforce_consumer_key = ""
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body.fetch("providers")).to eq(
        [{ "name" => "salesforce", "credentials_configured" => false }],
      )
      SiteSetting.salesforce_consumer_key = "test-client"
      SiteSetting.salesforce_username = "test@example.com"
      SiteSetting.salesforce_server_key_contents = "test-private-key"
      SiteSetting.salesforce_authorization_server_url = "https://login.salesforce.com"
      SiteSetting.hubspot_enabled = true
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body).to include(
        "configurations" => [],
        "providers" => [
          { "name" => "salesforce", "credentials_configured" => true },
          { "name" => "hubspot", "credentials_configured" => false },
        ],
      )
      SiteSetting.hubspot_portal_id = "12345"
      SiteSetting.hubspot_access_token = "HUBSPOT_ACCESS_TOKEN"
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body.fetch("providers").last).to eq(
        "name" => "hubspot",
        "credentials_configured" => true,
      )
    end
  end

  describe "topic access" do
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

  describe "#fields" do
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

  describe "available groups" do
    it "returns groups with only eligible members counted" do
      SiteSetting.allow_anonymous_mode = true
      anonymous_user = Fabricate(:user, trust_level: 1)
      AnonymousUser.create!(user: anonymous_user, master_user: user, active: true)
      members = [
        user,
        Fabricate(:user, suspended_till: 1.day.ago),
        Fabricate(:user, active: false),
        Fabricate(:user, staged: true),
        Fabricate(:user, suspended_till: 1.day.from_now),
        anonymous_user,
        Discourse.system_user,
      ]
      members.each { |member| sync_group.add(member) }
      bot_group = Fabricate(:group)
      bot_group.add(Discourse.system_user)
      sign_in(admin)

      get "/salesforce/admin/guided-sync/configurations.json"

      expect(response.parsed_body.fetch("groups")).to include(
        "id" => sync_group.id,
        "name" => sync_group.name,
        "user_count" => 2,
      )
      expect(response.parsed_body.fetch("groups")).to include(
        "id" => bot_group.id,
        "name" => bot_group.name,
        "user_count" => 0,
      )
      expect(
        response.parsed_body.fetch("groups").map { |group| group.fetch("name") },
      ).not_to include("everyone")
    end
  end

  describe "configuration persistence" do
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

    it "pins new and updated configurations to the instance returned by authentication" do
      sign_in(admin)
      record_id = nil

      %w[post put].each do |method|
        SiteSetting.salesforce_instance_url = "https://previous.salesforce.com/"
        Discourse.redis.del(Salesforce::Api::ACCESS_TOKEN_KEY)
        path =
          "/salesforce/admin/guided-sync/configurations#{record_id ? "/#{record_id}" : ""}.json"

        public_send(method, path, params: { configuration: configuration }, as: :json)

        expect(response).to have_http_status(method == "post" ? :created : :ok)
        record_id = response.parsed_body.dig("configuration", "id")
        record = DiscourseCrm::SyncConfiguration.find(record_id)
        expect(record.account).to eq(instance_url)
        expect(record.connection_changed?).to eq(false)
        expect(DiscourseCrm::SyncConfiguration.active).to include(record)
      end
    end

    it "saves multiple groups and rejects missing or unrestricted scopes" do
      sign_in(admin)
      second_group = Fabricate(:group)
      configuration[:group_ids] = [sync_group.id, second_group.id, sync_group.id]
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("configuration", "groups")).to eq(
        [sync_group.name, second_group.name].sort,
      )
      expect(response.parsed_body.dig("configuration", "connection_changed")).to eq(false)
      expect(response.parsed_body.dig("configuration", "group_ids")).to contain_exactly(
        sync_group.id,
        second_group.id,
      )

      [
        [],
        [sync_group.id, Group.maximum(:id) + 1],
        [Group::AUTO_GROUPS[:everyone]],
        [sync_group.name],
      ].each do |ids|
        configuration[:group_ids] = ids
        post "/salesforce/admin/guided-sync/configurations.json",
             params: {
               configuration: configuration,
             },
             as: :json
        expect(response).to have_http_status(:bad_request)
      end
    end

    it "persists static text and rejects blank or oversized values" do
      sign_in(admin)
      configuration[:mappings][1] = {
        source: "static",
        destination: "Company",
        policy: "overwrite",
        value: "Discourse",
      }
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("configuration", "mappings", 1, "value")).to eq("Discourse")
      [nil, "  ", "a" * 1001].each do |value|
        configuration[:mappings][1][:value] = value
        post "/salesforce/admin/guided-sync/configurations.json",
             params: {
               configuration: configuration,
             },
             as: :json
        expect(response).to have_http_status(:bad_request)
      end
    end

    it "rejects a mapping that reads a custom field other than an admin user field" do
      sign_in(admin)
      UserCustomField.create!(user_id: admin.id, name: "account_tier", value: "gold")
      configuration[:mappings][1] = {
        source: "custom_field:account_tier",
        destination: "Company",
        policy: "overwrite",
      }
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
    end

    it "validates mappings before activating and does not requeue backfill on ordinary edits" do
      sign_in(admin)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration:
               configuration.merge(
                 mappings: [{ source: "last", destination: "Bogus__c", policy: "overwrite" }],
               ),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.active).to be_empty
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:created)
      id = response.parsed_body.fetch("configuration").fetch("id")
      Jobs::DiscourseCrm::SyncOutboundConfiguration.clear
      put "/salesforce/admin/guided-sync/configurations/#{id}.json",
          params: {
            configuration:
              configuration.merge(name: "Renamed", create_contact: true, tag_names: ["support"]),
          },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(DiscourseCrm::SyncConfiguration.find(id).options).to eq({})
      expect(Jobs::DiscourseCrm::SyncOutboundConfiguration.jobs).to be_empty
      put "/salesforce/admin/guided-sync/configurations/#{id}.json",
          params: {
            configuration: configuration.merge(backfill: false),
          },
          as: :json
      expect(response).to have_http_status(:ok)
      put "/salesforce/admin/guided-sync/configurations/#{id}.json",
          params: {
            configuration: configuration,
          },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(Jobs::DiscourseCrm::SyncOutboundConfiguration.jobs.size).to eq(1)
    end

    it "rejects custom objects and nonexistent groups" do
      sign_in(admin)
      [
        configuration.merge(object: "DiscourseContact__c"),
        configuration.merge(group_ids: [Group.maximum(:id) + 1]),
      ].each do |invalid|
        post "/salesforce/admin/guided-sync/configurations.json",
             params: {
               configuration: invalid,
             },
             as: :json
        expect(response).to have_http_status(:bad_request)
      end
      expect(DiscourseCrm::SyncConfiguration.all).to be_empty
    end

    it "stores independent Lead and Contact configurations" do
      sign_in(admin)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:created)
      lead = response.parsed_body.fetch("configuration")
      expect(lead.fetch("group_ids")).to eq([sync_group.id])
      expect(
        Jobs::DiscourseCrm::SyncOutboundConfiguration.jobs.any? do |job|
          job["args"].first["configuration_id"] == lead["id"]
        end,
      ).to eq(true)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.merge(name: "Contact sync", object: "Contact"),
           },
           as: :json
      expect(response).to have_http_status(:created)
      contact = response.parsed_body.fetch("configuration")

      put "/salesforce/admin/guided-sync/configurations/#{lead.fetch("id")}.json",
          params: {
            configuration: configuration.merge(name: "Partner sync", backfill: false),
          },
          as: :json
      expect(response).to have_http_status(:ok)
      updated = response.parsed_body.fetch("configuration")
      expect(updated.slice("id", "name", "backfill")).to eq(
        "id" => lead.fetch("id"),
        "name" => "Partner sync",
        "backfill" => false,
      )
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(
        response.parsed_body.fetch("configurations").map { |record| record.except("sync_status") },
      ).to contain_exactly(updated.except("sync_status"), contact.except("sync_status"))

      delete "/salesforce/admin/guided-sync/configurations/#{lead.fetch("id")}.json"
      expect(response).to have_http_status(:no_content)
      expect(DiscourseCrm::SyncConfiguration.pluck(:id)).to eq([contact.fetch("id")])
      delete "/salesforce/admin/guided-sync/configurations/#{lead.fetch("id")}.json"
      expect(response).to have_http_status(:not_found)
    end

    it "loads tags for all topic configurations in one query" do
      sign_in(admin)
      tags = Fabricate.times(3, :tag)
      tags.each do |tag|
        Fabricate(
          :sync_configuration,
          kind: "topics",
          object: "Case",
          mappings: [],
          tag_ids: [tag.id],
        )
      end
      queries = track_sql_queries { get "/salesforce/admin/guided-sync/configurations.json" }
      expect(
        response
          .parsed_body
          .fetch("configurations")
          .flat_map { |record| record["tags"] }
          .pluck("id"),
      ).to eq(tags.map(&:id))
      expect(queries.grep(/FROM "tags"/).size).to eq(1)
    end

    it "counts each matching topic once and excludes private messages and deleted topics" do
      sign_in(admin)
      tags = Fabricate.times(2, :tag)
      Fabricate(:topic).tags = tags
      Fabricate(:topic).tags = [tags.first]
      Fabricate(:private_message_topic).tags = tags
      Fabricate(:topic, deleted_at: 1.day.ago).tags = tags
      Fabricate(:topic)
      post "/salesforce/admin/guided-sync/matching-topic-count.json",
           params: {
             tag_names: tags.map(&:name) + ["unsaved-tag"],
           },
           as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("count" => 2)
    end

    it "previews exact categories and narrows them when tags are selected" do
      sign_in(admin)
      category = Fabricate(:category)
      child = Fabricate(:category, parent_category_id: category.id)
      tag = Fabricate(:tag)
      Fabricate(:topic, category:).tags = [tag]
      Fabricate(:topic, category:)
      Fabricate(:topic, category: child).tags = [tag]

      post "/salesforce/admin/guided-sync/matching-topic-count.json",
           params: {
             category_ids: [category.id],
             tag_names: [tag.name],
           },
           as: :json
      expect(response.parsed_body).to eq("count" => 1)
      post "/salesforce/admin/guided-sync/matching-topic-count.json",
           params: {
             category_ids: [category.id],
             tag_names: ["unsaved-tag"],
           },
           as: :json
      expect(response.parsed_body).to eq("count" => 0)
      post "/salesforce/admin/guided-sync/matching-topic-count.json",
           params: {
             category_ids: [category.id],
           },
           as: :json
      expect(response.parsed_body).to eq("count" => Topic.listable_topics.where(category:).count)
    end

    it "keeps a renamed or deleted tag as a restriction until the admin removes it" do
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      sign_in(admin)
      category = Fabricate(:category)
      tag = Fabricate(:tag)
      old_name = tag.name
      settings =
        configuration.merge(
          kind: "topics",
          object: "Case",
          group_ids: [],
          mappings: [],
          category_ids: [category.id],
          tag_ids: [tag.id],
        )
      path = "/salesforce/admin/guided-sync/configurations"
      post "#{path}.json", params: { configuration: settings }, as: :json
      saved = response.parsed_body.fetch("configuration")
      url = "#{path}/#{saved.fetch("id")}.json"
      Jobs::DiscourseCrm::SyncOutboundTopics.clear

      tag.update!(name: "renamed-support")
      stale_settings = settings.except(:tag_ids).merge(tag_names: [old_name])
      put url, params: { configuration: stale_settings }, as: :json
      expect(response).to have_http_status(:bad_request)

      put url, params: { configuration: settings.merge(schedule: "weekly") }, as: :json
      expect(response.parsed_body.dig("configuration", "tags")).to eq(
        [{ "id" => tag.id, "name" => tag.name }],
      )
      expect(Tag.exists?(name: old_name)).to be(false)

      tag.destroy!
      get "#{path}.json"
      tags = response.parsed_body.fetch("configurations").sole.fetch("tags")
      expect(tags).to eq(
        [{ "id" => tag.id, "name" => I18n.t("discourse_crm.deleted_tag", id: tag.id) }],
      )
      put url, params: { configuration: settings.merge(tag_ids: tags.pluck("id")) }, as: :json
      expect(response).to have_http_status(:ok)
      expect(Jobs::DiscourseCrm::SyncOutboundTopics.jobs).to be_empty
      put url, params: { configuration: settings.merge(tag_ids: []) }, as: :json
      expect(response.parsed_body.dig("configuration", "tags")).to eq([])
      expect(Jobs::DiscourseCrm::SyncOutboundTopics.jobs.sole["args"].first["reason"]).to eq(
        "backfill",
      )
    end

    it "saves category-only scope and rejects a missing category on edit" do
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      sign_in(admin)
      category = Fabricate(:category)
      settings =
        configuration.merge(
          kind: "topics",
          object: "Case",
          group_ids: [],
          mappings: [],
          category_ids: [category.id],
        )
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: settings,
           },
           as: :json
      expect(response).to have_http_status(:created)
      saved = response.parsed_body.fetch("configuration")
      expect(saved).to include("category_ids" => [category.id], "tags" => [])
      put "/salesforce/admin/guided-sync/configurations/#{saved.fetch("id")}.json",
          params: {
            configuration: settings.merge(category_ids: [Category.maximum(:id) + 1]),
          },
          as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.find(saved.fetch("id")).category_ids).to eq(
        [category.id],
      )
    end

    it "creates and edits a tag-scoped Case configuration" do
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      describe_topic_object("Contact", %w[Id Email FirstName LastName Description LeadSource])
      SiteSetting.tagging_enabled = true
      sign_in(admin)
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body.fetch("topic_targets")).to eq(
        [{ "provider" => "salesforce", "object" => "Case" }],
      )
      tag = Fabricate(:tag)
      settings =
        configuration.merge(
          kind: "topics",
          object: "Case",
          group_ids: [],
          mappings: [],
          tag_names: [tag.name, "new-crm-tag"],
        )
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: settings,
           },
           as: :json
      expect(response).to have_http_status(:created)
      expect(Tag.where(name: "new-crm-tag").count).to eq(1)
      saved = response.parsed_body.fetch("configuration")
      expect(saved.fetch("tags").pluck("name")).to eq([tag.name, "new-crm-tag"])
      settings = settings.except(:tag_names).merge(tag_ids: saved.fetch("tags").pluck("id"))
      expect(saved.fetch("create_contact")).to be(false)
      expect(saved.fetch("convert_lead")).to be(false)
      Jobs::DiscourseCrm::SyncOutboundTopics.clear
      put "/salesforce/admin/guided-sync/configurations/#{saved.fetch("id")}.json",
          params: {
            configuration: settings.merge(create_contact: true),
          },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("configuration").fetch("create_contact")).to be(true)
      expect(Jobs::DiscourseCrm::SyncOutboundTopics.jobs.sole["args"].first).to include(
        "configuration_id" => saved.fetch("id"),
        "reason" => "retry",
      )

      put "/salesforce/admin/guided-sync/configurations/#{saved.fetch("id")}.json",
          params: {
            configuration: settings.merge(tag_ids: []),
          },
          as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.find(saved.fetch("id")).tag_names).to eq(
        [tag.name, "new-crm-tag"],
      )

      describe_topic_object(
        "Case",
        %w[CaseNumber Status Subject Description ContactId Origin],
        createable: false,
      )
      put "/salesforce/admin/guided-sync/configurations/#{saved.fetch("id")}.json",
          params: {
            configuration: settings,
          },
          as: :json
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body.fetch("error_type")).to eq("permissions")
      expect(DiscourseCrm::SyncConfiguration.find(saved.fetch("id")).create_contact).to be(true)
    end

    it "persists conversion only with Contact creation and rechecks permission on save" do
      sign_in(admin)
      SiteSetting.tagging_enabled = true
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      permission = stub_conversion_access
      permission
        .to_return(body: { records: [{ PermissionsConvertLeads: false }] }.to_json)
        .then
        .to_return(body: { records: [{ PermissionsConvertLeads: true }] }.to_json)
      settings =
        configuration.merge(
          kind: "topics",
          object: "Case",
          mappings: [],
          group_ids: [],
          tag_ids: [Fabricate(:tag).id],
          create_contact: true,
          convert_lead: true,
        )
      path = "/salesforce/admin/guided-sync/configurations"
      post "#{path}.json", params: { configuration: settings }, as: :json
      expect(response).to have_http_status(:bad_gateway)
      post "#{path}.json", params: { configuration: settings }, as: :json
      expect(response).to have_http_status(:created)
      saved = response.parsed_body.fetch("configuration")
      expect(saved.fetch("convert_lead")).to be(true)
      put "#{path}/#{saved.fetch("id")}.json",
          params: {
            configuration: settings.merge(create_contact: false),
          },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(DiscourseCrm::SyncConfiguration.find(saved.fetch("id")).convert_lead?).to be(false)
    end

    it "rolls back new tags when another selected tag is invalid" do
      SiteSetting.tagging_enabled = true
      sign_in(admin)
      describe_topic_object("Case", %w[CaseNumber Status Subject Description ContactId Origin])
      describe_topic_object("CaseComment", %w[ParentId CommentBody IsPublished])
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration:
               configuration.merge(
                 kind: "topics",
                 object: "Case",
                 group_ids: [],
                 mappings: [],
                 tag_names: %w[fresh-support-tag .],
               ),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(Tag.exists?(name: "fresh-support-tag")).to be(false)
      expect(DiscourseCrm::SyncConfiguration.all).to be_empty
    end

    it "rejects an unsupported kind for Case configurations" do
      sign_in(admin)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.merge(kind: "posts", object: "Case"),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.all).to be_empty
    end

    it "rejects invalid configurations and changes to the target object" do
      sign_in(admin)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.merge(name: ""),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.all).to be_empty
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      record = response.parsed_body.fetch("configuration")
      put "/salesforce/admin/guided-sync/configurations/#{record.fetch("id")}.json",
          params: {
            configuration: configuration.merge(object: "Contact"),
          },
          as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.pluck(:id, :object)).to eq(
        [[record.fetch("id"), "Lead"]],
      )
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

  describe "hubspot configurations" do
    include_context "with hubspot spec helper"

    let(:configuration) do
      {
        provider: "hubspot",
        direction: "inbound",
        kind: "users",
        object: "contact",
        name: "Import contacts",
        schedule: "daily",
        backfill: true,
        mappings: [
          { id: 1, object: "contact", source: "lifecyclestage" },
          { id: 2, object: "contact", source: "jobtitle" },
        ],
      }
    end

    it "reports invalid options as validation errors and retries failed members on save" do
      sign_in(admin)
      sync_group.add(user)
      fields =
        hubspot_properties +
          [
            {
              name: "stage",
              label: "Stage",
              type: "enumeration",
              fieldType: "select",
              options: [{ value: "customer", label: "Customer" }],
            },
          ]
      stub_request(:get, hubspot_url("properties/contacts")).to_return(
        body: { results: fields }.to_json,
      )
      params = {
        provider: "hubspot",
        direction: "outbound",
        kind: "users",
        object: "contact",
        name: "Push contacts",
        schedule: "manual",
        backfill: false,
        group_ids: [sync_group.id],
        mappings: [
          {
            source: "static",
            destination: "stage",
            policy: "overwrite",
            value: "private-invalid-value",
          },
        ],
      }
      logs =
        track_log_messages do
          post "/salesforce/admin/guided-sync/configurations.json",
               params: {
                 configuration: params,
               },
               as: :json
        end
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error_type"]).to eq("invalid_property_value")
      expect(response.parsed_body["errors"].join).to include("stage")
      expect(response.body).not_to include("private-invalid-value")
      expect(logs.warnings).to be_empty

      params[:mappings][0][:value] = "customer"
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: params,
           },
           as: :json
      expect(response).to have_http_status(:created)
      record = DiscourseCrm::SyncConfiguration.find(response.parsed_body["configuration"]["id"])
      DiscourseCrm::SyncConfiguration.record_result(
        record.id,
        user.id,
        error: Hubspot::InvalidApiResponse.new("rejected", status: 403),
      )
      removed_user = Fabricate(:user)
      DiscourseCrm::SyncConfiguration.record_result(
        record.id,
        removed_user.id,
        error: Hubspot::InvalidApiResponse.new("rejected", status: 400),
      )
      expect(record.record_link_for(user.id)).to be_nil
      Jobs::Hubspot::PushUserBatch.clear

      put "/salesforce/admin/guided-sync/configurations/#{record.id}.json",
          params: {
            configuration: params,
          },
          as: :json
      expect(response).to have_http_status(:ok)
      expect(Jobs::Hubspot::PushUserBatch.jobs.map { |job| job["args"].first }).to contain_exactly(
        hash_including(
          "configuration_id" => record.id,
          "user_ids" => [user.id],
          "reason" => "retry",
        ),
      )
    end

    it "saves Discourse destinations and rejects mappings that would loop" do
      sign_in(admin)
      stub_hubspot_properties(%w[lifecyclestage jobtitle])
      title = Fabricate(:user_field, name: "Job title", field_type: "text")
      destination = "user_field_#{title.id}"
      Fabricate(
        :sync_configuration,
        provider: "hubspot",
        account: "12345",
        object: "contact",
        name: "Push titles",
        mappings: [
          { "source" => destination, "destination" => "jobtitle", "policy" => "overwrite" },
        ],
      )
      configuration[:mappings][1].merge!(destination: destination, policy: "overwrite")

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq(
        "errors" => [
          "These mappings would keep copying a value back to where it came from: HubSpot contact.jobtitle → Discourse Job title → HubSpot contact.jobtitle. Remove one of these mappings or set one of them to keep the existing value.",
        ],
        "error_type" => "invalid_mapping",
        "mapping_index" => 1,
      )

      DiscourseCrm::SyncConfiguration.outbound.delete_all
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("configuration", "mappings", 1)).to eq(
        "id" => 2,
        "object" => "contact",
        "source" => "jobtitle",
        "destination" => destination,
        "policy" => "overwrite",
      )
    end

    it "creates, lists and rejects hubspot configurations, including a malformed group list" do
      sign_in(admin)
      stub_hubspot_properties(%w[lifecyclestage jobtitle])

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:created)
      record = response.parsed_body.fetch("configuration")
      expect(record).to include(
        "provider" => "hubspot",
        "direction" => "inbound",
        "kind" => "users",
        "object" => "contact",
        "group_ids" => [],
        "mappings" => [
          { "id" => 1, "object" => "contact", "source" => "lifecyclestage" },
          { "id" => 2, "object" => "contact", "source" => "jobtitle" },
        ],
      )
      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body.fetch("configurations").map { |row| row.fetch("id") }).to eq(
        [record.fetch("id")],
      )

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.except(:direction),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.merge(name: "Second import"),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(DiscourseCrm::SyncConfiguration.count).to eq(1)
    end

    it "refuses hubspot configurations while the provider is disabled" do
      sign_in(admin)
      SiteSetting.hubspot_enabled = false

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json
      expect(response).to have_http_status(:bad_request)
      expect(a_request(:any, /api.hubapi.com/)).not_to have_been_made
      expect(DiscourseCrm::SyncConfiguration.all).to be_empty
    end
  end

  context "with a HubSpot outbound flow" do
    include_context "with hubspot spec helper"

    it "saves a push alongside a pull with Salesforce disabled" do
      SiteSetting.salesforce_enabled = false
      sign_in(admin)
      group = Fabricate(:group)
      pull = Fabricate(:hubspot_sync_configuration)
      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: {
               provider: "hubspot",
               direction: "outbound",
               kind: "users",
               object: "contact",
               name: "Send members",
               schedule: "daily",
               backfill: false,
               group_ids: [group.id],
               mappings: [{ source: "first", destination: "firstname", policy: "keep" }],
             },
           },
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body["configuration"]).to include(
        "provider" => "hubspot",
        "direction" => "outbound",
        "object" => "contact",
      )
      expect(pull.reload).to be_inbound

      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body.fetch("topic_targets")).to eq(
        [{ "provider" => "hubspot", "object" => "ticket" }],
      )
      expect(response.parsed_body["targets"]).to eq(
        [{ "provider" => "hubspot", "object" => "contact" }],
      )
      expect(response.parsed_body["pull_targets"]).to eq(
        [
          { "provider" => "hubspot", "object" => "contact" },
          { "provider" => "hubspot", "object" => "company" },
        ],
      )
      expect(response.parsed_body["configurations"].size).to eq(2)
    end
  end

  describe "salesforce pull configurations" do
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

    let(:configuration) do
      {
        provider: "salesforce",
        direction: "inbound",
        kind: "users",
        object: "Contact",
        name: "Pull contacts",
        schedule: "daily",
        backfill: false,
        mappings: [
          { id: 1, object: "Contact", source: "Name", destination: "name", policy: "keep" },
          { id: 2, object: "Contact", source: "Title" },
        ],
      }
    end

    before do
      sign_in(admin)
      stub_request(:get, "#{api_path}/Contact/describe").to_return(body: { fields: fields }.to_json)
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

    it "rejects unusable fields, creates one pull per object and lists Salesforce objects as pull targets" do
      # Unreadable field types, and types a Discourse field cannot hold.
      [
        { id: 1, object: "Contact", source: "MailingAddress" },
        { id: 1, object: "Contact", source: "Birthdate", destination: "name", policy: "keep" },
      ].each do |mapping|
        post "/salesforce/admin/guided-sync/configurations.json",
             params: {
               configuration: configuration.merge(mappings: [mapping]),
             },
             as: :json
        expect(response).to have_http_status(:bad_request)
      end

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration,
           },
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig("configuration", "mappings")).to eq(
        [
          {
            "id" => 1,
            "object" => "Contact",
            "source" => "Name",
            "destination" => "name",
            "policy" => "keep",
          },
          { "id" => 2, "object" => "Contact", "source" => "Title" },
        ],
      )

      post "/salesforce/admin/guided-sync/configurations.json",
           params: {
             configuration: configuration.merge(name: "Second pull"),
           },
           as: :json
      expect(response).to have_http_status(:bad_request)

      get "/salesforce/admin/guided-sync/configurations.json"
      expect(response.parsed_body["pull_targets"]).to eq(
        [
          { "provider" => "salesforce", "object" => "Lead" },
          { "provider" => "salesforce", "object" => "Contact" },
        ],
      )
    end
  end
end
