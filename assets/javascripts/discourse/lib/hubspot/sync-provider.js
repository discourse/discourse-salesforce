// Mirrors Hubspot::InboundUsersFlow::FULL_NAME.
const FULL_NAME = "firstname+lastname";

export default {
  enabledSetting: "hubspot_enabled",
  name: "HubSpot",
  icon: "fab-hubspot",
  objectIcons: {
    contact: "address-book",
    company: "building",
    ticket: "ticket",
  },
  emailField: "email",
  metadataUrl: "/salesforce/admin/hubspot/properties.json",
  targets: {
    contact: {
      translationKey: "Contact",
      requiredFields: [],
      createMappings: () => [
        { id: 1, source: "first", destination: "firstname", policy: "keep" },
        { id: 2, source: "last", destination: "lastname", policy: "keep" },
      ],
    },
  },
  topics: {
    ticket: {
      defaultName: "salesforce.guided_sync.default_names.ticket.topics",
      accessUrl: "/salesforce/admin/hubspot/topic-access.json",
      scheduleLabel: "salesforce.guided_sync.hubspot.ticket_schedule",
      scheduleHelp: "salesforce.guided_sync.hubspot.ticket_schedule_help",
      contactLabel: "salesforce.guided_sync.hubspot.create_contact",
      contactHelp: "salesforce.guided_sync.hubspot.create_contact_help",
    },
  },
  pull: {
    metadataUrl: "/salesforce/admin/hubspot/properties.json",
    fields: (result) => result.properties,
    objects: {
      contact: {
        translationKey: "hubspot_contact",
        createMappings: () => [
          { source: FULL_NAME, destination: "name", policy: "keep" },
          { source: "website", destination: "website", policy: "keep" },
        ],
      },
      company: {
        translationKey: "hubspot_company",
        kind: "companies",
        storeOnly: true,
        description: "salesforce.guided_sync.hubspot.companies_description",
        createMappings: () => [{ source: "name" }, { source: "domain" }],
      },
    },
  },
};
