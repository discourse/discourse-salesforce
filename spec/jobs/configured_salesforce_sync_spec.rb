# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe Jobs::SyncSalesforceUser do
  include_context "with salesforce spec helper"

  fab!(:user) { Fabricate(:user, name: "Alex Morgan", active: true) }
  fab!(:group)
  let!(:configuration) do
    Fabricate(
      :sync_configuration,
      groups: [group],
      object: "Lead",
      account: instance_url,
      mappings: [
        { "source" => "last", "destination" => "LastName", "policy" => "keep" },
        {
          "source" => "static",
          "value" => "Unknown",
          "destination" => "Company",
          "policy" => "keep",
        },
        { "source" => "trust", "destination" => "Trust__c", "policy" => "overwrite" },
      ],
    )
  end
  let(:fields) do
    %w[Email LastName Company Trust__c].map do |name|
      {
        name: name,
        type: name == "Trust__c" ? "int" : "string",
        createable: true,
        updateable: true,
      }
    end
  end

  before do
    SiteSetting.enable_guided_sync_configuration = true
    user.activate
    group.add(user)
    stub_salesforce_person_lookup("Contact", user.email)
    stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: fields }.to_json)
    stub_request(:get, query_path).with(
      query: {
        q:
          "SELECT Id, IsConverted, ConvertedContactId FROM Lead WHERE Email = '#{user.email}' AND IsConverted = true",
      },
    ).to_return(body: { totalSize: 0, records: [] }.to_json)
  end

  def run_sync(reason = "backfill")
    Jobs::SyncSalesforceUser.new.execute(
      configuration_id: configuration.id,
      user_id: user.id,
      reason: reason,
    )
  end

  it "skips active users whose current email is unconfirmed" do
    user.email_tokens.delete_all
    user.email_tokens.create!(email: user.email, scope: EmailToken.scopes[:signup])
    expect(user.reload).to be_active
    expect(user.email_confirmed?).to eq(false)

    run_sync

    expect(a_request(:get, query_path)).not_to have_been_made
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(a_request(:patch, %r{/sobjects/})).not_to have_been_made
    expect(user.reload.salesforce_lead_id).to be_nil
  end

  it "resumes skipped sync after an already-active member confirms their email" do
    user.email_tokens.delete_all
    token = Fabricate(:email_token, user: user)
    expect(user.reload).to be_active
    expect(user.email_confirmed?).to eq(false)
    run_sync
    expect(a_request(:get, query_path)).not_to have_been_made
    Jobs::SyncSalesforceUser.clear

    EmailToken.confirm(token.token, scope: EmailToken.scopes[:signup])

    jobs =
      Jobs::SyncSalesforceUser
        .jobs
        .map { |job| job["args"].first }
        .select { |args| args["configuration_id"] == configuration.id }
    expect(jobs).to contain_exactly(hash_including("user_id" => user.id, "reason" => "change"))
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    create =
      stub_request(:post, "#{api_path}/Lead").to_return(
        status: 201,
        body: { id: "confirmed-lead" }.to_json,
      )

    Jobs::SyncSalesforceUser.new.execute(jobs.first.symbolize_keys)

    expect(create).to have_been_requested.once
    expect(user.reload.salesforce_lead_id).to eq("confirmed-lead")
  end

  it "records one failure and retains the CRM link if saving the fingerprint fails" do
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_request(:post, "#{api_path}/Lead").to_return(body: { id: "lead123" }.to_json)
    DiscourseCrm::SyncState
      .stubs(:store)
      .with(configuration.id, user.id, has_key(:fingerprint))
      .raises(ActiveRecord::Deadlocked)
    DiscourseCrm::SyncState.stubs(:store).with(configuration.id, user.id, has_key(:error))

    expect { run_sync }.to raise_error(ActiveRecord::Deadlocked)
    expect(configuration.record_link_for(user.id).external_id).to eq("lead123")
    expect(DiscourseCrm::SyncAttempt.where(user_id: user.id).pluck(:outcome)).to eq(["failed"])
  end

  it "sends encrypted fields to Salesforce while redacting them from sync history" do
    fields.find { |field| field[:name] == "Company" }[:type] = "encryptedstring"
    stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: fields }.to_json)
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_request(:post, "#{api_path}/Lead").with(
      body: hash_including("Company" => "Unknown"),
    ).to_return(body: { id: "lead123" }.to_json)
    run_sync
    expect(DiscourseCrm::SyncAttempt.sole.diagnostics).to eq({})
  end

  [false, true].each do |hubspot_enabled|
    it "creates and retains a Salesforce Lead with HubSpot #{hubspot_enabled ? "enabled but unconfigured" : "disabled"}" do
      SiteSetting.hubspot_enabled = hubspot_enabled
      SiteSetting.hubspot_portal_id = ""
      SiteSetting.hubspot_access_token = ""
      stub_salesforce_person_lookup(
        "Lead",
        user.email,
        records: [],
        fields: %w[LastName Company Trust__c],
      )
      create =
        stub_request(:post, "#{api_path}/Lead").with(
          body: {
            Email: user.email,
            LastName: "Morgan",
            Company: "Unknown",
            Trust__c: user.trust_level,
          },
        ).to_return(status: 201, body: { id: "lead123" }.to_json)
      run_sync
      expect(user.reload.salesforce_lead_id).to eq("lead123")
      stub_request(:get, "#{api_path}/Lead/lead123").to_return(
        body: {
          Id: "lead123",
          LastName: "Morgan",
          Company: "Unknown",
          Trust__c: user.trust_level,
        }.to_json,
      )
      user.primary_email.update!(email: "new-address@example.com")
      user.reload.activate
      run_sync
      expect(create).to have_been_requested.once
      expect(a_request(:patch, %r{/sobjects/})).not_to have_been_made
      expect(a_request(:any, /api\.hubapi\.com/)).not_to have_been_made
    end
  end

  it "skips Lead creation when Contacts already match the email without linking or updating them" do
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_salesforce_person_lookup(
      "Contact",
      user.email,
      records: [{ Id: "contact1" }, { Id: "contact2" }],
    )

    run_sync

    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(a_request(:patch, %r{/sobjects/})).not_to have_been_made
    expect(configuration.record_link_for(user.id)).to be_nil
    expect(user.reload.salesforce_lead_id).to be_nil
    expect(user.salesforce_contact_id).to be_nil
    expect(configuration.reload.sync_status["error"]).to be_nil
    expect(configuration.last_synced_at).to be_present
    expect(DiscourseCrm::SyncAttempt.last).to have_attributes(
      user_id: user.id,
      outcome: "skipped",
      reason: "skipped_existing_contact",
    )
  end

  [503, 400].each do |status|
    it "does not create a Lead when the Contact lookup returns #{status}" do
      stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
      stub_request(:get, query_path).with(
        query: {
          q: "SELECT Id FROM Contact WHERE Email = '#{user.email}'",
        },
      ).to_return(status: status, body: [{ errorCode: "INVALID_TYPE" }].to_json)

      expect { run_sync }.to raise_error(Salesforce::InvalidApiResponse)

      expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
      expect(configuration.reload.sync_status["error"]).to eq("Salesforce::InvalidApiResponse")
    end
  end

  it "sends static text on creation and respects ownership on updates" do
    configuration.update!(
      mappings:
        configuration.mappings +
          [
            {
              "source" => "static",
              "destination" => "LeadSource",
              "policy" => "overwrite",
              "value" => "Discourse",
            },
          ],
    )
    fields << { name: "LeadSource", type: "picklist", createable: true, updateable: true }
    stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: fields }.to_json)
    stub_request(:get, query_path).with(
      query: {
        q:
          "SELECT Id, IsConverted, ConvertedContactId FROM Lead WHERE Email = '#{user.email}' AND IsConverted = true",
      },
    ).to_return(body: { totalSize: 0, records: [] }.to_json)

    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      records: [],
      fields: %w[LastName Company Trust__c LeadSource],
    )
    create =
      stub_request(:post, "#{api_path}/Lead").with(
        body: {
          Email: user.email,
          LastName: "Morgan",
          Company: "Unknown",
          Trust__c: user.trust_level,
          LeadSource: "Discourse",
        },
      ).to_return(status: 201, body: { id: "lead123" }.to_json)
    run_sync
    expect(create).to have_been_requested.once
    stub_request(:get, "#{api_path}/Lead/lead123").to_return(
      body: {
        Id: "lead123",
        LastName: "Morgan",
        Company: "Unknown",
        Trust__c: user.trust_level,
        LeadSource: "Web",
      }.to_json,
    )
    update =
      stub_request(:patch, "#{api_path}/Lead/lead123").with(
        body: {
          LeadSource: "Discourse",
        },
      ).to_return(status: 204)
    run_sync
    mappings = configuration.mappings.deep_dup
    mappings.last["policy"] = "keep"
    configuration.update!(mappings: mappings)
    run_sync
    expect(update).to have_been_requested.once
  end

  it "sends a mapped user field and syncs on change only when its value changed" do
    tier = Fabricate(:user_field, name: "Tier")
    configuration.update!(
      mappings:
        configuration.mappings +
          [
            {
              "source" => "user_field_#{tier.id}",
              "destination" => "Tier__c",
              "policy" => "overwrite",
            },
          ],
    )
    fields << { name: "Tier__c", type: "string", createable: true, updateable: true }
    stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: fields }.to_json)
    user.custom_fields["user_field_#{tier.id}"] = "gold"
    user.save_custom_fields
    record = {
      Id: "lead123",
      LastName: "Morgan",
      Company: "Unknown",
      Trust__c: user.trust_level,
      Tier__c: "gold",
    }
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: record,
      fields: %w[LastName Company Trust__c Tier__c],
    )
    stub_request(:get, "#{api_path}/Lead/lead123").to_return(body: record.to_json)
    run_sync("change")
    user.update_columns(locale: "fr")
    run_sync("change")
    expect(a_request(:get, "#{api_path}/Lead/lead123")).not_to have_been_made

    user.custom_fields["user_field_#{tier.id}"] = "silver"
    user.save_custom_fields
    update =
      stub_request(:patch, "#{api_path}/Lead/lead123").with(body: { Tier__c: "silver" }).to_return(
        status: 204,
      )
    run_sync("change")
    expect(update).to have_been_requested.once
  end

  context "when a linked Contact returns 404" do
    let(:old_id) { "003000000000001AAA" }
    let(:new_id) { "003000000000002AAA" }
    let(:deleted_records) { [{ Id: old_id, IsDeleted: true, MasterRecordId: nil }] }

    before do
      configuration.update!(
        object: "Contact",
        mappings: [{ "source" => "last", "destination" => "LastName", "policy" => "keep" }],
      )
      user.salesforce_contact_id = old_id
      DiscourseCrm::RecordLink.link!(
        provider: "salesforce",
        account: instance_url,
        object: "Contact",
        user_id: user.id,
        external_id: old_id,
      )
      stub_request(:get, "#{api_path}/Contact/describe").to_return(body: { fields: fields }.to_json)
      stub_request(:get, "#{api_path}/Contact/#{old_id}").to_return(status: 404, body: "[]")
      stub_request(:get, query_all_path).with(
        query: {
          q: "SELECT Id, IsDeleted, MasterRecordId FROM Contact WHERE Id = '#{old_id}'",
        },
      ).to_return(body: { records: deleted_records }.to_json)
    end

    it "relinks to a unique email match after a confirmed deletion" do
      stub_salesforce_person_lookup(
        "Contact",
        user.email,
        fields: %w[LastName],
        record: {
          Id: new_id,
          LastName: "Morgan",
        },
      )
      run_sync
      expect(configuration.record_link_for(user.id).external_id).to eq(new_id)
      expect(user.reload.salesforce_contact_id).to eq(new_id)
      expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
    end

    it "creates a replacement when there is no email match" do
      stub_salesforce_person_lookup("Contact", user.email, fields: %w[LastName])
      stub_request(:post, "#{api_path}/Contact").to_return(
        status: 201,
        body: { id: new_id }.to_json,
      )
      run_sync
      expect(configuration.record_link_for(user.id).external_id).to eq(new_id)
      expect(user.reload.salesforce_contact_id).to eq(new_id)
    end

    context "when Salesforce cannot confirm deletion" do
      let(:deleted_records) { [] }

      it "keeps the link and reports the lookup failure" do
        expect { run_sync }.to raise_error(Salesforce::InvalidApiResponse)
        expect(configuration.record_link_for(user.id).external_id).to eq(old_id)
        expect(a_request(:post, "#{api_path}/Contact")).not_to have_been_made
      end
    end
  end

  it "recreates a confirmed deleted Lead and relinks subsequent retries" do
    old_id = "00Qbm00000v6wJpEAI"
    DiscourseCrm::RecordLink.link!(
      provider: "salesforce",
      account: instance_url,
      object: "Lead",
      user_id: user.id,
      external_id: old_id,
    )
    stub_request(:get, "#{api_path}/Lead/#{old_id}").to_return(status: 404, body: "[]")
    query = "SELECT Id, IsDeleted, IsConverted, ConvertedContactId FROM Lead WHERE Id = '#{old_id}'"
    stub_request(:get, "#{instance_url}services/data/v49.0/queryAll/").with(
      query: {
        q: query,
      },
    ).to_return(body: { records: [{ Id: old_id, IsDeleted: true, IsConverted: false }] }.to_json)
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      records: [],
      fields: %w[LastName Company Trust__c],
    )
    create =
      stub_request(:post, "#{api_path}/Lead").to_return(
        status: 201,
        body: { id: "newlead" }.to_json,
      )
    run_sync
    expect(user.reload.salesforce_lead_id).to eq("newlead")
    stub_request(:get, "#{api_path}/Lead/newlead").to_return(
      body: {
        Id: "newlead",
        LastName: "Morgan",
        Company: "Unknown",
        Trust__c: user.trust_level,
      }.to_json,
    )
    run_sync
    expect(create).to have_been_requested.once
  end

  it "rechecks unchanged sources after skipping recreation of a deleted Lead with a Contact" do
    lead_id = "00Qbm00000v6wJpEAI"
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: {
        Id: lead_id,
        LastName: "Morgan",
        Company: "Unknown",
        Trust__c: user.trust_level,
      },
      fields: %w[LastName Company Trust__c],
    )
    run_sync("change")
    state = DiscourseCrm::SyncState.find_by!(configuration: configuration, user_id: user.id)
    expect(state.fingerprint).to be_present

    stub_request(:get, "#{api_path}/Lead/#{lead_id}").to_return(status: 404, body: "[]")
    stub_request(:get, "#{instance_url}services/data/v49.0/queryAll/").with(
      query: {
        q:
          "SELECT Id, IsDeleted, IsConverted, ConvertedContactId FROM Lead WHERE Id = '#{lead_id}'",
      },
    ).to_return(body: { records: [{ Id: lead_id, IsDeleted: true, IsConverted: false }] }.to_json)
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_salesforce_person_lookup("Contact", user.email, id: "existing-contact")

    run_sync("scheduled")

    expect(state.reload.fingerprint).to be_nil
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    stub_salesforce_person_lookup("Contact", user.email)
    create =
      stub_request(:post, "#{api_path}/Lead").to_return(
        status: 201,
        body: { id: "replacement" }.to_json,
      )

    run_sync("change")

    expect(create).to have_been_requested.once
    expect(user.reload.salesforce_lead_id).to eq("replacement")
    expect(state.reload.fingerprint).to be_present
  end

  it "does not recreate inaccessible or converted Leads" do
    old_id = "00Qbm00000v6wJpEAI"
    DiscourseCrm::RecordLink.link!(
      provider: "salesforce",
      account: instance_url,
      object: "Lead",
      user_id: user.id,
      external_id: old_id,
    )
    stub_request(:get, "#{api_path}/Lead/#{old_id}").to_return(status: 404, body: "[]")
    query = "SELECT Id, IsDeleted, IsConverted, ConvertedContactId FROM Lead WHERE Id = '#{old_id}'"
    lookup =
      stub_request(:get, "#{instance_url}services/data/v49.0/queryAll/")
        .with(query: { q: query })
        .to_return(body: { records: [] }.to_json)
        .then
        .to_return(
          body: {
            records: [
              { Id: old_id, IsDeleted: true, IsConverted: true, ConvertedContactId: "contact-123" },
            ],
          }.to_json,
        )
    expect { run_sync }.to raise_error(Salesforce::ConfiguredUserSync::MissingLinkedRecord)
    attempt = DiscourseCrm::SyncAttempt.where(configuration_id: configuration.id).last
    expect(DiscourseCrm::FailureReason.for(attempt)).to eq(
      I18n.t("discourse_crm.sync_activity.errors.missing_person_link"),
    )
    expect { run_sync }.not_to raise_error
    expect(lookup).to have_been_requested.twice
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
  end

  it "retires a linked converted Lead and skips future syncs without creating a replacement" do
    lead_id = "00Qbm00000v6wJpEAI"
    lead_scope = { provider: "salesforce", account: instance_url, object: "Lead", user_id: user.id }
    contact_scope = lead_scope.merge(object: "Contact")
    DiscourseCrm::RecordLink.link!(**lead_scope, external_id: lead_id)
    linked_lead =
      stub_request(:get, "#{api_path}/Lead/#{lead_id}").to_return(
        body: { Id: lead_id, IsConverted: true, ConvertedContactId: "contact-123" }.to_json,
      )

    run_sync
    run_sync

    expect(linked_lead).to have_been_requested.once
    expect(DiscourseCrm::RecordLink.find_by(**lead_scope).converted_to_id).to eq("contact-123")
    expect(DiscourseCrm::RecordLink.find_by(**contact_scope).external_id).to eq("contact-123")
    expect(user.reload.salesforce_lead_id).to be_nil
    expect(user.salesforce_contact_id).to eq("contact-123")
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(a_request(:patch, %r{/sobjects/Lead/})).not_to have_been_made
  end

  it "reconciles a converted Lead found by email instead of creating a replacement" do
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_request(:get, query_path).with(
      query: {
        q:
          "SELECT Id, IsConverted, ConvertedContactId FROM Lead WHERE Email = '#{user.email}' AND IsConverted = true",
      },
    ).to_return(
      body: {
        totalSize: 1,
        records: [
          { Id: "00Qbm00000v6wJpEAI", IsConverted: true, ConvertedContactId: "contact-456" },
        ],
      }.to_json,
    )

    run_sync

    expect(user.reload.salesforce_lead_id).to be_nil
    expect(user.salesforce_contact_id).to eq("contact-456")
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(
      DiscourseCrm::RecordLink.find_by(
        provider: "salesforce",
        account: instance_url,
        object: "Lead",
        user_id: user.id,
      ).converted_to_id,
    ).to eq("contact-456")
  end

  it "creates Contacts independently from Leads" do
    configuration.update!(
      object: "Contact",
      mappings: [{ "source" => "last", "destination" => "LastName", "policy" => "keep" }],
    )
    stub_request(:get, "#{api_path}/Contact/describe").to_return(body: { fields: fields }.to_json)
    stub_salesforce_person_lookup("Contact", user.email, records: [], fields: %w[LastName])
    create =
      stub_request(:post, "#{api_path}/Contact").with(
        body: {
          Email: user.email,
          LastName: "Morgan",
        },
      ).to_return(status: 201, body: { id: "contact123" }.to_json)
    run_sync
    expect(create).to have_been_requested.once
    expect(
      a_request(:get, query_path).with(
        query: {
          q: "SELECT Id FROM Contact WHERE Email = '#{user.email}'",
        },
      ),
    ).not_to have_been_made
    expect(user.reload.salesforce_contact_id).to eq("contact123")
    expect(user.salesforce_lead_id).to be_nil
  end

  it "retries a failed linked user after the batch cannot find its record" do
    stub_salesforce_person_lookup("Lead", user.email, fields: %w[LastName Company Trust__c])
    stub_request(:post, "#{api_path}/Lead").to_return(status: 201, body: { id: "lead123" }.to_json)
    run_sync
    DiscourseCrm::SyncConfiguration.record_result(
      configuration.id,
      user.id,
      error: Salesforce::InvalidApiResponse.new("failed"),
    )
    Jobs::SyncSalesforceUserBatch.clear
    Jobs::SyncSalesforceUser.clear
    DiscourseCrm::ConfigurationScheduler.configuration_saved(
      configuration.reload,
      group_ids_changed: false,
    )
    stub_request(:get, %r{/query/}).to_return(body: { totalSize: 0, records: [] }.to_json)
    Jobs::SyncSalesforceUserBatch.new.execute(
      Jobs::SyncSalesforceUserBatch.jobs.first["args"].first.symbolize_keys,
    )
    fetch =
      stub_request(:get, "#{api_path}/Lead/lead123").to_return(
        body: {
          Id: "lead123",
          LastName: "Morgan",
          Company: "Unknown",
          Trust__c: user.trust_level,
        }.to_json,
      )
    Jobs::SyncSalesforceUser.new.execute(
      Jobs::SyncSalesforceUser.jobs.first["args"].first.symbolize_keys,
    )
    expect(fetch).to have_been_requested.once
    expect(configuration.reload.sync_status["error"]).to be_nil
  end

  it "propagates transient failures for retry and clears the affected user's error after success" do
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: {
        Id: "lead123",
        LastName: "CRM name",
        Company: "Company",
        Trust__c: 99,
      },
      fields: %w[LastName Company Trust__c],
    )
    stub_request(:patch, "#{api_path}/Lead/lead123")
      .to_return(status: 503)
      .then
      .to_return(status: 204)
    expect { run_sync }.to raise_error(Salesforce::InvalidApiResponse)
    expect(configuration.reload.sync_status["error"]).to be_present
    stub_request(:get, "#{api_path}/Lead/lead123").to_return(
      body: { Id: "lead123", LastName: "CRM name", Company: "Company", Trust__c: 99 }.to_json,
    )
    run_sync
    expect(configuration.reload.sync_status).not_to have_key("error")
  end

  it "rejects unsupported mappings and changed Salesforce instances before writing" do
    mappings = configuration.mappings.deep_dup
    mappings.first["destination"] = "LastName FROM Contact"
    configuration.update!(mappings: mappings)
    expect { run_sync }.not_to raise_error
    expect(configuration.reload.sync_status["error"]).to eq("Discourse::InvalidParameters")
    configuration.update!(account: "https://other.my.salesforce.com")
    Jobs::SyncSalesforceUser.clear
    DiscourseEvent.trigger(:user_updated, user, ["name"])
    expect(Jobs::SyncSalesforceUser.jobs).to be_empty
    expect { run_sync }.not_to raise_error
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(a_request(:patch, %r{/sobjects/})).not_to have_been_made
  end

  it "uses real rolling post counts and excludes old and private-message posts" do
    Fabricate(:post, user: user, created_at: 31.days.ago)
    Fabricate(:post, user: user, created_at: 2.days.ago)
    Fabricate(:post, user: user, topic: Fabricate(:private_message_topic, user: user))
    configuration.update!(
      mappings:
        configuration.mappings +
          [{ "source" => "posts30", "destination" => "Posts30__c", "policy" => "overwrite" }],
    )
    fields << { name: "Posts30__c", type: "int", createable: true, updateable: true }
    stub_request(:get, "#{api_path}/Lead/describe").to_return(body: { fields: fields }.to_json)
    stub_request(:get, query_path).with(
      query: {
        q:
          "SELECT Id, IsConverted, ConvertedContactId FROM Lead WHERE Email = '#{user.email}' AND IsConverted = true",
      },
    ).to_return(body: { totalSize: 0, records: [] }.to_json)

    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: {
        Id: "lead123",
        LastName: "CRM",
        Company: "CRM",
        Trust__c: user.trust_level,
        Posts30__c: 100,
      },
      fields: %w[LastName Company Trust__c Posts30__c],
    )
    update =
      stub_request(:patch, "#{api_path}/Lead/lead123").with(body: { Posts30__c: 1 }).to_return(
        status: 204,
      )
    run_sync("scheduled")
    expect(update).to have_been_requested.once
  end

  it "enqueues profile changes for matching configurations" do
    Jobs::SyncSalesforceUser.clear
    DiscourseEvent.trigger(:user_updated, user, ["name"])
    expect(Jobs::SyncSalesforceUser.jobs.map { |job| job["args"].first }).to include(
      hash_including(
        "user_id" => user.id,
        "configuration_id" => configuration.id,
        "reason" => "change",
      ),
    )
  end

  it "skips unchanged profile requests but retries failures and refreshes scheduled syncs" do
    record = { Id: "lead123", LastName: "Morgan", Company: "Unknown", Trust__c: user.trust_level }
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: record,
      fields: %w[LastName Company Trust__c],
    )
    linked = stub_request(:get, "#{api_path}/Lead/lead123").to_return(body: record.to_json)
    run_sync("change")
    run_sync("change")
    user.update_columns(locale: "fr")
    run_sync("change")
    expect(linked).not_to have_been_requested

    user.update_columns(trust_level: user.trust_level + 1)
    update =
      stub_request(:patch, "#{api_path}/Lead/lead123")
        .to_return(status: 503, body: "unavailable")
        .then
        .to_return(status: 204)
    expect { run_sync("change") }.to raise_error(Salesforce::InvalidApiResponse)
    run_sync("change")
    expect(update).to have_been_requested.twice
    run_sync("change")
    expect(linked).to have_been_requested.twice
    run_sync("scheduled")
    expect(linked).to have_been_requested.times(3)
  end

  it "retries an unchanged profile event after a scheduled refresh fails" do
    record = { Id: "lead123", LastName: "Morgan", Company: "Unknown", Trust__c: user.trust_level }
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: record,
      fields: %w[LastName Company Trust__c],
    )
    run_sync("change")
    linked =
      stub_request(:get, "#{api_path}/Lead/lead123")
        .to_return(status: 503, body: "unavailable")
        .then
        .to_return(body: record.to_json)

    expect { run_sync("scheduled") }.to raise_error(Salesforce::InvalidApiResponse)
    expect(configuration.reload.sync_status["error"]).to be_present
    run_sync("change")
    run_sync("change")

    expect(linked).to have_been_requested.twice
    expect(configuration.reload.sync_status["error"]).to be_nil
  end

  it "reuses metadata while refreshing the linked Salesforce record on every scheduled run" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    record = { Id: "lead123", LastName: "CRM", Company: "CRM", Trust__c: user.trust_level }
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: record,
      fields: %w[LastName Company Trust__c],
    )
    linked = stub_request(:get, "#{api_path}/Lead/lead123").to_return(body: record.to_json)

    run_sync("scheduled")
    run_sync("scheduled")
    run_sync("scheduled")

    expect(a_request(:get, "#{api_path}/Lead/describe")).to have_been_made.once
    expect(linked).to have_been_requested.twice
  end

  it "preserves nonempty Salesforce values, fills blanks, and overwrites selected fields" do
    contact_lookup = stub_salesforce_person_lookup("Contact", user.email, id: "existing-contact")
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      record: {
        Id: "lead123",
        LastName: "CRM name",
        Company: "",
        Trust__c: 99,
      },
      fields: %w[LastName Company Trust__c],
    )
    update =
      stub_request(:patch, "#{api_path}/Lead/lead123").with(
        body: { Company: "Unknown", Trust__c: user.trust_level }.to_json,
      ).to_return(status: 204)
    run_sync
    expect(update).to have_been_requested.once
    expect(contact_lookup).not_to have_been_requested
    expect(configuration.reload.last_synced_at).to be_present
  end

  it "rejects ambiguous matches without writing and records a failure" do
    stub_salesforce_person_lookup(
      "Lead",
      user.email,
      records: [{ Id: "one" }, { Id: "two" }],
      fields: %w[LastName Company Trust__c],
    )
    expect { run_sync }.not_to raise_error
    expect(a_request(:post, "#{api_path}/Lead")).not_to have_been_made
    expect(a_request(:patch, %r{/sobjects/})).not_to have_been_made
    expect(configuration.reload.sync_status["error"]).to eq("Salesforce::AmbiguousEmailMatch")
  end

  it "does not write for removed members, deleted configurations, or disabled features" do
    group.remove(user)
    run_sync
    group.add(user)
    SiteSetting.enable_guided_sync_configuration = false
    run_sync
    SiteSetting.enable_guided_sync_configuration = true
    configuration.destroy!
    run_sync
    expect(a_request(:get, %r{/sobjects/})).not_to have_been_made
  end

  it "does not run inactive configurations or disabled backfills" do
    configuration.update!(active: false)
    run_sync
    configuration.update!(active: true, backfill: false)
    run_sync
    expect(a_request(:get, %r{/sobjects/})).not_to have_been_made
  end

  it "enqueues group membership work and backfills only eligible current members" do
    Jobs::SyncSalesforceUser.clear
    newcomer = Fabricate(:user)
    group.add(newcomer)
    expect(
      Jobs::SyncSalesforceUser
        .jobs
        .map { |job| job["args"].first }
        .select { |args| args["configuration_id"] == configuration.id },
    ).to include(hash_including("user_id" => newcomer.id, "reason" => "join"))
    group.add(Fabricate(:user, active: false))
    group.add(Discourse.system_user)
    Jobs::SyncSalesforceUser.clear
    Jobs::SyncSalesforceUserBatch.clear
    Jobs::DiscourseCrm::SyncOutboundConfiguration.new.execute(
      configuration_id: configuration.id,
      reason: "backfill",
    )
    expect(Jobs::SyncSalesforceUser.jobs).to be_empty
    expect(
      Jobs::SyncSalesforceUserBatch.jobs.flat_map { |job| job["args"].first["user_ids"] },
    ).to contain_exactly(user.id, newcomer.id)
  end

  it "schedules linked members and failed first pushes without backfilling untouched members" do
    existing = Fabricate(:user)
    group.add(existing)
    DiscourseCrm::RecordLink.link!(
      provider: "salesforce",
      account: instance_url,
      object: "Lead",
      user_id: existing.id,
      external_id: "lead-existing",
    )
    failed = Fabricate(:verified_user)
    group.add(failed)
    DiscourseCrm::SyncConfiguration.record_result(
      configuration.id,
      failed.id,
      error: Salesforce::InvalidCredentials.new,
    )
    configuration.update!(backfill: false)
    Jobs::SyncSalesforceUserBatch.clear

    Jobs::DiscourseCrm::SyncOutboundConfiguration.new.execute(
      configuration_id: configuration.id,
      reason: "scheduled",
    )

    expect(
      Jobs::SyncSalesforceUserBatch.jobs.flat_map { |job| job["args"].first["user_ids"] },
    ).to contain_exactly(existing.id, failed.id)
  end

  it "syncs the union of groups once and continues syncing members of another selected group" do
    second_group = Fabricate(:group)
    newcomer = Fabricate(:user)
    configuration.configuration_groups.create!(group_id: second_group.id)
    second_group.add(user)
    Jobs::SyncSalesforceUser.clear
    second_group.add(newcomer)
    jobs =
      Jobs::SyncSalesforceUser
        .jobs
        .map { |job| job["args"].first }
        .select { |args| args["configuration_id"] == configuration.id }
    expect(jobs).to contain_exactly(hash_including("user_id" => newcomer.id, "reason" => "join"))

    Jobs::SyncSalesforceUserBatch.clear
    Jobs::DiscourseCrm::SyncOutboundConfiguration.new.execute(
      configuration_id: configuration.id,
      reason: "backfill",
    )
    expect(
      Jobs::SyncSalesforceUserBatch.jobs.flat_map { |job| job["args"].first["user_ids"] },
    ).to contain_exactly(user.id, newcomer.id)

    lookup =
      stub_salesforce_person_lookup(
        "Lead",
        user.email,
        record: {
          Id: "scoped-lead",
          LastName: "CRM",
          Company: "CRM",
          Trust__c: 0,
        },
        fields: %w[LastName Company Trust__c],
      )
    update =
      stub_request(:patch, "#{api_path}/Lead/scoped-lead").with(
        body: {
          Trust__c: user.trust_level,
        },
      ).to_return(status: 204)
    linked_record =
      stub_request(:get, "#{api_path}/Lead/scoped-lead").to_return(
        body: { Id: "scoped-lead", LastName: "CRM", Company: "CRM", Trust__c: 0 }.to_json,
      )

    group.remove(user)
    run_sync("change")
    expect(user.reload.salesforce_lead_id).to eq("scoped-lead")
    expect(update).to have_been_requested.once

    second_group.remove(user)
    user.update_columns(trust_level: user.trust_level + 1)
    run_sync("change")

    expect(lookup).to have_been_requested.once
    expect(update).to have_been_requested.once
    expect(linked_record).not_to have_been_requested
  end

  it "schedules a daily refresh once after 02:00 UTC" do
    freeze_time Time.utc(2026, 10, 23, 1)
    Jobs::DiscourseCrm::SyncOutboundConfiguration.clear
    Jobs::SyncSalesforceConfigurations.new.execute({})
    expect(Jobs::DiscourseCrm::SyncOutboundConfiguration.jobs).to be_empty
    freeze_time Time.utc(2026, 10, 23, 2)
    2.times { Jobs::SyncSalesforceConfigurations.new.execute({}) }
    expect(Jobs::DiscourseCrm::SyncOutboundConfiguration.jobs.size).to eq(1)
  end
end
