# frozen_string_literal: true

Fabricator(:salesforce_case, class_name: ::Salesforce::Case) do
  topic
  uid { sequence(:uid) { |i| "case#{i}" } }
  contact_id { sequence(:contact_id) { |i| "contact#{i}" } }
  subject "This is case title"
  description "This is the description of the Salesforce case."
  number "345678"
  status "New"
  last_synced_at 1.minute.ago
end

Fabricator(:verified_user, from: :user) { after_create { |user| user.activate } }

Fabricator(:sync_configuration, class_name: ::DiscourseCrm::SyncConfiguration) do
  transient :groups

  provider "salesforce"
  direction "outbound"
  account { SiteSetting.salesforce_instance_url }
  name "Lead sync"
  kind "users"
  object "Lead"
  schedule "daily"
  backfill true
  active true
  mappings do
    [
      { "source" => "last", "destination" => "LastName", "policy" => "keep" },
      {
        "source" => "static",
        "value" => "Unknown",
        "destination" => "Company",
        "policy" => "keep",
      },
    ]
  end

  after_create do |configuration, transients|
    Array(transients[:groups]).each do |group|
      configuration.configuration_groups.create!(group_id: group.id)
    end
  end
end

Fabricator(:hubspot_sync_configuration, class_name: DiscourseCrm::SyncConfiguration) do
  provider "hubspot"
  direction "inbound"
  account { SiteSetting.hubspot_portal_id }
  name "Import contacts"
  kind "users"
  object "contact"
  schedule "daily"
  backfill true
  active true
  mappings do
    [
      { "id" => 1, "object" => "contact", "source" => "lifecyclestage" },
      { "id" => 2, "object" => "contact", "source" => "jobtitle" },
    ]
  end
end

Fabricator(:hubspot_company_pull, class_name: DiscourseCrm::SyncConfiguration) do
  provider "hubspot"
  direction "inbound"
  kind "companies"
  account { SiteSetting.hubspot_portal_id }
  name "Pull HubSpot companies"
  object "company"
  schedule "daily"
  backfill true
  active true
  mappings do
    [
      { "id" => 1, "object" => "company", "source" => "name" },
      { "id" => 2, "object" => "company", "source" => "plan_tier" },
    ]
  end
end

Fabricator(:salesforce_pull_configuration, class_name: DiscourseCrm::SyncConfiguration) do
  provider "salesforce"
  direction "inbound"
  account { SiteSetting.salesforce_instance_url }
  name "Pull contacts"
  kind "users"
  object "Contact"
  schedule "daily"
  backfill true
  active true
  mappings do
    [
      { "id" => 1, "object" => "Contact", "source" => "Title" },
      {
        "id" => 2,
        "object" => "Contact",
        "source" => "Name",
        "destination" => "name",
        "policy" => "overwrite",
      },
    ]
  end
end

Fabricator(:crm_segment, class_name: DiscourseCrm::Segment) do
  name "Enterprise customers"
  conditions do
    {
      "all" => [
        {
          "id" => 1,
          "object" => "company",
          "property" => "plan_tier",
          "operator" => "contains",
          "value" => "enterprise",
        },
      ],
    }
  end
end

Fabricator(:crm_record, class_name: DiscourseCrm::Record) do
  provider "hubspot"
  account { SiteSetting.hubspot_portal_id }
  object "contact"
  external_id { sequence(:external_id) { |i| "contact-#{i}" } }
  data { { "lifecyclestage" => "customer" } }
end

Fabricator(:crm_card_template, class_name: DiscourseCrm::CardTemplate) { name "Enterprise card" }

Fabricator(:crm_record_link, class_name: DiscourseCrm::RecordLink) do
  provider "hubspot"
  account { SiteSetting.hubspot_portal_id }
  object "contact"
  direction "inbound"
end

Fabricator(:hubspot_card_pull, from: :hubspot_sync_configuration) do
  mappings do
    [
      { "id" => 1, "object" => "contact", "source" => "lifecyclestage" },
      { "id" => 2, "object" => "contact", "source" => "jobtitle" },
      { "id" => 3, "object" => "contact", "source" => "is_champion" },
      { "id" => 4, "object" => "company", "source" => "name" },
      { "id" => 5, "object" => "company", "source" => "plan_tier" },
    ]
  end
  property_metadata do
    {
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
        "is_champion" => {
          "label" => "Champion",
          "options" => {
          },
          "type" => "boolean",
        },
      },
      "company" => {
        "name" => {
          "label" => "Company name",
          "options" => {
          },
          "type" => "text",
        },
        "plan_tier" => {
          "label" => "Plan tier",
          "options" => {
            "enterprise" => "Enterprise",
          },
          "type" => "picklist",
        },
      },
    }
  end
end
