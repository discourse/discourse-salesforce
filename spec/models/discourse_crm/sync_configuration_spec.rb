# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::SyncConfiguration do
  fab!(:group)
  fab!(:user) { Fabricate(:user, active: true) }
  fab!(:other_user) { Fabricate(:user, active: true) }

  before do
    SiteSetting.salesforce_enabled = true
    SiteSetting.enable_guided_sync_configuration = true
    SiteSetting.salesforce_instance_url = "https://current.salesforce.com"
  end

  let!(:configuration) { Fabricate(:sync_configuration, groups: [group]) }

  it "selects only active current-account configurations" do
    stale =
      Fabricate(:sync_configuration, account: "https://previous.salesforce.com", groups: [group])
    inactive = Fabricate(:sync_configuration, active: false, groups: [group])

    expect(described_class.active).to eq([configuration])
    expect(stale.connection_changed?).to eq(true)
    expect(configuration.connection_changed?).to eq(false)
    expect(described_class.for_provider("salesforce")).to contain_exactly(configuration, inactive)
    SiteSetting.enable_guided_sync_configuration = false
    expect(described_class.active).to be_empty
  end

  it "rejects unsupported providers before contacting Salesforce" do
    expect {
      described_class.create_or_update!(
        { provider: "pipedrive" },
        id: nil,
        guardian: Fabricate(:admin).guardian,
      )
    }.to raise_error(Discourse::InvalidParameters, /provider/)
  end

  it "requires provider, direction and kind and keeps them fixed after creation" do
    admin = Fabricate(:admin)
    params = {
      provider: "salesforce",
      direction: "outbound",
      kind: "users",
      object: "Lead",
      name: "Lead sync",
      schedule: "daily",
      group_ids: [group.id],
      mappings: [],
    }

    %i[direction kind].each do |attribute|
      expect {
        described_class.create_or_update!(
          params.except(attribute),
          id: nil,
          guardian: admin.guardian,
        )
      }.to raise_error(Discourse::InvalidParameters, /#{attribute}/)
    end

    %w[provider direction kind object].each do |attribute|
      expect {
        described_class.create_or_update!(
          {
            "provider" => "salesforce",
            "direction" => "outbound",
            "kind" => "users",
            "object" => "Lead",
            "group_ids" => [group.id],
          }.merge(attribute => "other"),
          id: configuration.id,
          guardian: admin.guardian,
        )
      }.to raise_error(Discourse::InvalidParameters, /#{attribute}/)
    end
    expect(configuration.reload.slice(:provider, :direction, :kind, :object)).to eq(
      "provider" => "salesforce",
      "direction" => "outbound",
      "kind" => "users",
      "object" => "Lead",
    )
  end

  it "validates direction, kind and object against the provider" do
    expect(Fabricate.build(:sync_configuration, direction: "inbound")).to be_valid
    expect(Fabricate.build(:sync_configuration, direction: "inbound", object: "Case")).to be_invalid
    expect(Fabricate.build(:sync_configuration, direction: "sideways")).to be_invalid
    expect(Fabricate.build(:sync_configuration, kind: "posts")).to be_invalid
    expect(Fabricate.build(:hubspot_sync_configuration, direction: "outbound")).to be_valid
    expect(Fabricate.build(:hubspot_sync_configuration, object: "Lead")).to be_invalid
    expect(Fabricate.build(:hubspot_sync_configuration)).to be_valid
  end

  context "with hubspot configurations" do
    include_context "with hubspot spec helper"

    it "activates hubspot rows only when the provider is enabled for the current portal" do
      hubspot = Fabricate(:hubspot_sync_configuration)
      stale = Fabricate(:hubspot_sync_configuration, account: "99999")

      expect(described_class.active).to contain_exactly(configuration, hubspot)
      expect(stale.connection_changed?).to eq(true)
      expect(hubspot.connection_changed?).to eq(false)

      SiteSetting.hubspot_enabled = false
      expect(described_class.active).to eq([configuration])
      SiteSetting.hubspot_enabled = true
      SiteSetting.salesforce_enabled = false
      expect(described_class.active).to eq([hubspot])
    end

    it "allows a single inbound configuration per portal, enforced by the database too" do
      Fabricate(:hubspot_sync_configuration)

      expect(Fabricate.build(:hubspot_sync_configuration)).to be_invalid
      expect(Fabricate.build(:hubspot_sync_configuration, account: "99999")).to be_valid
      expect { Fabricate.build(:hubspot_sync_configuration).save!(validate: false) }.to raise_error(
        ActiveRecord::RecordNotUnique,
      )
    end

    it "rejects hubspot configurations while the provider is disabled" do
      stub_hubspot_properties(%w[lifecyclestage])
      admin = Fabricate(:admin)
      params = {
        provider: "hubspot",
        direction: "inbound",
        kind: "users",
        object: "contact",
        name: "Import contacts",
        schedule: "daily",
        mappings: [{ id: 1, object: "contact", source: "lifecyclestage" }],
      }

      SiteSetting.hubspot_enabled = false
      expect {
        described_class.create_or_update!(params, id: nil, guardian: admin.guardian)
      }.to raise_error(Discourse::InvalidParameters, /provider/)
      expect(described_class.where(provider: "hubspot")).to be_empty
    end

    it "creates a hubspot configuration without groups after checking the selected properties" do
      stub_hubspot_properties(%w[lifecyclestage jobtitle])
      admin = Fabricate(:admin)
      params = {
        provider: "hubspot",
        direction: "inbound",
        kind: "users",
        object: "contact",
        name: "Import contacts",
        schedule: "weekly",
        backfill: true,
        mappings: [
          { id: 1, object: "contact", source: "lifecyclestage" },
          { id: 2, object: "contact", source: "jobtitle" },
        ],
      }
      Jobs::Hubspot::SyncConfiguration.clear

      record = described_class.create_or_update!(params, id: nil, guardian: admin.guardian)

      expect(record.slice(:provider, :direction, :account, :kind, :object)).to eq(
        "provider" => "hubspot",
        "direction" => "inbound",
        "account" => "12345",
        "kind" => "users",
        "object" => "contact",
      )
      expect(record.groups).to be_empty
      expect(
        Jobs::Hubspot::SyncConfiguration.jobs.map { |job| job["args"].first },
      ).to contain_exactly(hash_including("configuration_id" => record.id, "reason" => "backfill"))

      [
        [{ id: 1, object: "contact", source: "missing_property" }],
        [
          { id: 1, object: "contact", source: "jobtitle" },
          { id: 2, object: "contact", source: "jobtitle" },
        ],
        [{ id: 1, object: "contact", destination: "jobtitle" }],
        [{ id: 1, source: "jobtitle" }],
        [{ id: 1, object: "deal", source: "jobtitle" }],
      ].each do |mappings|
        expect {
          described_class.create_or_update!(
            params.merge(mappings: mappings),
            id: record.id,
            guardian: admin.guardian,
          )
        }.to raise_error(Discourse::InvalidParameters, /mappings/)
      end
      expect(a_request(:get, hubspot_url("properties/companies"))).not_to have_been_made
      expect {
        described_class.create_or_update!(
          params.merge(name: "Second import"),
          id: nil,
          guardian: admin.guardian,
        )
      }.to raise_error(Discourse::InvalidParameters, /configuration/)
    end

    it "saves company pulls with company fields only, rejecting Discourse fields and groups, and starts a backfill" do
      stub_hubspot_properties(%w[lifecyclestage])
      stub_hubspot_properties(%w[name plan_tier], object: "company")
      admin = Fabricate(:admin)
      params = {
        provider: "hubspot",
        direction: "inbound",
        kind: "companies",
        object: "company",
        name: "Pull companies",
        schedule: "daily",
        backfill: true,
        mappings: [
          { id: 1, object: "company", source: "name" },
          { id: 2, object: "company", source: "plan_tier" },
        ],
      }
      Jobs::Hubspot::PullCompanies.clear

      record = described_class.create_or_update!(params, id: nil, guardian: admin.guardian)

      expect(record).to have_attributes(kind: "companies", object: "company", account: "12345")
      expect(Jobs::Hubspot::PullCompanies.jobs.map { |job| job["args"].first }).to contain_exactly(
        hash_including("configuration_id" => record.id, "reason" => "backfill"),
      )
      [
        [{ id: 1, object: "company", source: "lifecyclestage" }],
        [
          { id: 1, object: "company", source: "name" },
          { id: 2, object: "company", source: "name" },
        ],
        [{ id: 1, object: "contact", source: "name" }],
        [{ id: 1, object: "company", source: "name", destination: "bio", policy: "keep" }],
      ].each do |mappings|
        expect {
          described_class.create_or_update!(
            params.merge(mappings: mappings),
            id: record.id,
            guardian: admin.guardian,
          )
        }.to raise_error(Discourse::InvalidParameters, /mappings/)
      end
      expect {
        described_class.create_or_update!(
          params.merge(kind: "users", mappings: [{ id: 1, object: "contact", source: "name" }]),
          id: nil,
          guardian: admin.guardian,
        )
      }.to raise_error(Discourse::InvalidParameters)
      expect {
        described_class.create_or_update!(
          params.merge(group_ids: [Fabricate(:group).id]),
          id: record.id,
          guardian: admin.guardian,
        )
      }.to raise_error(Discourse::InvalidParameters, /group_ids/)
    end

    it "stores the labels and types of the mapped properties when saved and refreshed" do
      stub_request(:get, hubspot_url("properties/contacts")).to_return(
        body: {
          results: [
            {
              name: "lifecyclestage",
              label: "Lifecycle stage",
              type: "enumeration",
              fieldType: "radio",
              options: [{ value: "lead", label: "Lead" }, { value: "customer", label: "Customer" }],
            },
            { name: "jobtitle", label: "Job title", type: "string", fieldType: "text" },
            { name: "city", label: "City", type: "string", fieldType: "text" },
          ],
        }.to_json,
      )
      params = {
        provider: "hubspot",
        direction: "inbound",
        kind: "users",
        object: "contact",
        name: "Import contacts",
        schedule: "weekly",
        backfill: true,
        mappings: [
          { id: 1, object: "contact", source: "lifecyclestage" },
          { id: 2, object: "contact", source: "jobtitle" },
        ],
      }

      record =
        described_class.create_or_update!(params, id: nil, guardian: Fabricate(:admin).guardian)

      expect(record.reload.property_metadata).to eq(
        "contact" => {
          "lifecyclestage" => {
            "label" => "Lifecycle stage",
            "options" => {
              "lead" => "Lead",
              "customer" => "Customer",
            },
            "type" => "picklist",
          },
          "jobtitle" => {
            "label" => "Job title",
            "options" => {
            },
            "type" => "text",
          },
        },
      )
      expect(record.property_label("contact", "lifecyclestage")).to eq("Lifecycle stage")
      expect(record.property_label("contact", "city")).to eq("city")
      expect(record.value_label("contact", "lifecyclestage", "lead")).to eq("Lead")
      expect(record.value_label("contact", "lifecyclestage", "other")).to eq("other")
      expect(record.value_label("contact", "jobtitle", "CTO")).to eq("CTO")
      expect(record.property_type("contact", "lifecyclestage")).to eq("picklist")
      expect(record.property_type("contact", "city")).to be_nil

      stub_request(:get, hubspot_url("properties/contacts")).to_return(status: 500)
      record.refresh_property_metadata!
      expect(record.reload.property_metadata.dig("contact", "jobtitle", "label")).to eq("Job title")

      Rails.cache.clear
      stub_request(:get, hubspot_url("properties/contacts")).to_return(
        body: {
          results: [
            { name: "lifecyclestage", label: "Stage", type: "string", fieldType: "text" },
            { name: "jobtitle", label: "Title", type: "number", fieldType: "number" },
          ],
        }.to_json,
      )
      record.refresh_property_metadata!
      expect(record.reload.property_metadata).to eq(
        "contact" => {
          "lifecyclestage" => {
            "label" => "Stage",
            "options" => {
            },
            "type" => "text",
          },
          "jobtitle" => {
            "label" => "Title",
            "options" => {
            },
            "type" => "number",
          },
        },
      )
    end

    it "stores single checkboxes as booleans and single-choice properties as picklists" do
      stub_request(:get, hubspot_url("properties/contacts")).to_return(
        body: {
          results: [
            { name: "is_champion", label: "Champion", type: "bool", fieldType: "booleancheckbox" },
            {
              name: "opted_in",
              label: "Opted in",
              type: "enumeration",
              fieldType: "booleancheckbox",
            },
            { name: "plan", label: "Plan", type: "enumeration", fieldType: "select" },
            { name: "products", label: "Products", type: "enumeration", fieldType: "checkbox" },
            { name: "renewal", label: "Renewal", type: "datetime", fieldType: "date" },
          ],
        }.to_json,
      )
      hubspot =
        Fabricate(
          :hubspot_sync_configuration,
          mappings:
            %w[is_champion opted_in plan products renewal].each_with_index.map do |source, index|
              { "id" => index + 1, "object" => "contact", "source" => source }
            end,
        )

      hubspot.refresh_property_metadata!(refresh: true)

      expect(
        %w[is_champion opted_in plan products renewal].index_with do |name|
          hubspot.property_type("contact", name)
        end,
      ).to eq(
        "is_champion" => "boolean",
        "opted_in" => "boolean",
        "plan" => "picklist",
        "products" => "text",
        "renewal" => "date",
      )
    end

    it "lists the properties its mappings keep, plus those its company pull stores" do
      SiteSetting.hubspot_enabled = true
      SiteSetting.enable_guided_sync_configuration = true
      hubspot =
        Fabricate(
          :hubspot_sync_configuration,
          mappings: [
            { "id" => 1, "object" => "contact", "source" => "jobtitle" },
            { "id" => 2, "object" => "contact", "source" => "jobtitle" },
          ],
        )
      Fabricate(
        :hubspot_company_pull,
        mappings: [{ "id" => 1, "object" => "company", "source" => "plan_tier" }],
      )

      expect(hubspot.pulled_properties).to eq(
        [{ object: "contact", name: "jobtitle" }, { object: "company", name: "plan_tier" }],
      )
    end

    it "re-evaluates its active contact pull's segments when a company pull finishes" do
      SiteSetting.crm_segments_enabled = true
      hubspot = Fabricate(:hubspot_sync_configuration)
      companies = Fabricate(:hubspot_company_pull)
      Jobs::DiscourseCrm::EvaluateSegments.clear

      companies.finish_pull(Time.zone.now, "recorded")

      expect(
        Jobs::DiscourseCrm::EvaluateSegments.jobs.map do |job|
          job["args"].first["configuration_id"]
        end,
      ).to eq([hubspot.id])

      hubspot.update!(active: false)
      Jobs::DiscourseCrm::EvaluateSegments.clear
      companies.finish_pull(1.minute.from_now, "recorded")
      expect(Jobs::DiscourseCrm::EvaluateSegments.jobs).to be_empty
    end

    it "removes its segments with the configuration but keeps the group's members" do
      hubspot = Fabricate(:hubspot_sync_configuration)
      segment = Fabricate(:crm_segment, configuration: hubspot, group_id: group.id)
      segment.members.create!(user:)
      group.add(user)

      described_class.remove!(hubspot.id, guardian: Fabricate(:admin).guardian)

      expect(DiscourseCrm::Segment.where(id: segment.id)).to be_empty
      expect(DiscourseCrm::SegmentMember.where(segment_id: segment.id)).to be_empty
      expect(group.reload.users).to eq([user])
    end

    it "removes its card templates with the configuration" do
      hubspot = Fabricate(:hubspot_sync_configuration)
      card_template = Fabricate(:crm_card_template, configuration: hubspot)
      Fabricate(:crm_segment, configuration: hubspot, card_template:)

      described_class.remove!(hubspot.id, guardian: Fabricate(:admin).guardian)

      expect(DiscourseCrm::CardTemplate.where(id: card_template.id)).to be_empty
    end

    it "keeps links and records when the configuration is removed" do
      hubspot = Fabricate(:hubspot_sync_configuration)
      DiscourseCrm::RecordLink.link_many!(
        [
          {
            provider: "hubspot",
            account: "12345",
            object: "contact",
            user_id: user.id,
            external_id: "501",
          },
        ],
      )
      record = Fabricate(:crm_record, external_id: "501")

      described_class.remove!(hubspot.id, guardian: Fabricate(:admin).guardian)

      expect(DiscourseCrm::RecordLink.where(user_id: user.id).pluck(:external_id)).to eq(["501"])
      expect(DiscourseCrm::Record.where(id: record.id)).to exist
    end
  end

  context "with salesforce pulls" do
    include_context "with salesforce spec helper"

    it "stores the labels and types of the mapped fields, keeping picklists apart from other text" do
      stub_request(:get, "#{api_path}/Contact/describe").to_return(
        body: {
          fields: [
            { name: "Title", label: "Job Title", type: "string", custom: false },
            { name: "Level__c", label: "Level", type: "picklist", custom: true },
            { name: "Products__c", label: "Products", type: "multipicklist", custom: true },
            { name: "Champion__c", label: "Champion", type: "boolean", custom: true },
            { name: "Seats__c", label: "Seats", type: "double", custom: true },
          ],
        }.to_json,
      )
      pull =
        Fabricate(
          :salesforce_pull_configuration,
          mappings:
            %w[Title Level__c Products__c Champion__c Seats__c]
              .each_with_index
              .map do |source, index|
              { "id" => index + 1, "object" => "Contact", "source" => source }
            end,
        )

      pull.refresh_property_metadata!(refresh: true)

      expect(pull.reload.property_metadata).to eq(
        "Contact" => {
          "Title" => {
            "label" => "Job Title",
            "type" => "text",
          },
          "Level__c" => {
            "label" => "Level",
            "type" => "picklist",
          },
          "Products__c" => {
            "label" => "Products",
            "type" => "text",
          },
          "Champion__c" => {
            "label" => "Champion",
            "type" => "boolean",
          },
          "Seats__c" => {
            "label" => "Seats",
            "type" => "number",
          },
        },
      )
    end
  end

  it "removes group scopes and sync states together with the configuration" do
    DiscourseCrm::SyncState.store(configuration.id, user.id, fingerprint: "abc")

    described_class.remove!(configuration.id, guardian: Fabricate(:admin).guardian)

    expect(
      DiscourseCrm::SyncConfigurationGroup.where(configuration_id: configuration.id),
    ).to be_empty
    expect(DiscourseCrm::SyncState.where(configuration_id: configuration.id)).to be_empty
    expect {
      described_class.remove!(configuration.id, guardian: Fabricate(:admin).guardian)
    }.to raise_error(Discourse::NotFound)
  end

  it "keeps unresolved user errors when another user syncs successfully" do
    group.add(user)
    group.add(other_user)

    described_class.record_result(
      configuration.id,
      user.id,
      error: Salesforce::InvalidApiResponse.new,
    )
    described_class.record_result(configuration.id, other_user.id)

    expect(configuration.reload.sync_status["error"]).to eq("Salesforce::InvalidApiResponse")
    expect(configuration.sync_states.where.not(error: nil).pluck(:user_id)).to eq([user.id])
    expect(configuration.last_synced_at).to be_present
  end

  it "hides user errors once they are no longer eligible members" do
    group.add(user)
    described_class.record_result(
      configuration.id,
      user.id,
      error: Salesforce::InvalidApiResponse.new,
    )

    group.remove(user)

    expect(configuration.reload.sync_status).not_to have_key("error")
  end

  it "reads status without writing" do
    described_class.record_result(configuration.id, user.id)

    queries = track_sql_queries { configuration.reload.sync_status }

    expect(queries.grep(/(?:INSERT INTO|UPDATE|DELETE FROM)/i)).to be_empty

    group.add(user)
    described_class.record_result(
      configuration.id,
      user.id,
      error: Salesforce::InvalidApiResponse.new,
    )
    status = nil
    queries = track_sql_queries { status = configuration.reload.sync_status }

    expect(status["error"]).to eq("Salesforce::InvalidApiResponse")
    expect(status["last_error_at"]).to be_present
    expect(queries.grep(/(?:INSERT INTO|UPDATE|DELETE FROM)/i)).to be_empty
  end

  it "keeps remaining user failures visible when individual syncs recover a failed batch" do
    other_user = Fabricate(:user)
    group.add(user)
    group.add(other_user)
    described_class.record_batch_failure(
      configuration.id,
      [user.id, other_user.id],
      error: Salesforce::InvalidApiResponse.new,
    )

    described_class.record_result(configuration.id, user.id)
    expect(configuration.reload.last_error).to be_nil
    expect(configuration.sync_status["error"]).to eq("Salesforce::InvalidApiResponse")

    described_class.record_result(configuration.id, other_user.id)
    expect(configuration.reload.sync_status).not_to have_key("error")
  end

  it "stores batch errors separately from user errors and clears them on batch success" do
    described_class.record_result(configuration.id, error: Salesforce::InvalidApiResponse.new)

    expect(configuration.reload.last_error).to eq("Salesforce::InvalidApiResponse")
    expect(configuration.sync_status["error"]).to eq("Salesforce::InvalidApiResponse")

    described_class.record_batch_success(configuration.id)

    expect(configuration.reload.sync_status).not_to have_key("error")
  end
end
