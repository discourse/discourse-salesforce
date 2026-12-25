function companyMapping(id) {
  return {
    id,
    source: "static",
    value: "Unknown",
    destination: "Company",
    policy: "keep",
  };
}

function contactMappings() {
  return [
    { id: 1, source: "first", destination: "FirstName", policy: "keep" },
    { id: 2, source: "last", destination: "LastName", policy: "keep" },
    { id: 3, source: "profile", destination: "Description", policy: "keep" },
  ];
}

export default {
  enabledSetting: "salesforce_enabled",
  name: "Salesforce",
  icon: "fab-salesforce",
  objectIcons: {
    Lead: "user-plus",
    Contact: "address-book",
    Case: "briefcase",
  },
  emailField: "Email",
  metadataUrl: "/salesforce/admin/guided-sync/fields.json",
  targets: {
    Lead: {
      translationKey: "Lead",
      requiredFields: ["LastName", "Company"],
      createMappings: () => [...contactMappings(), companyMapping(6)],
      adaptMappings: (mappings, nextId) =>
        mappings.some((mapping) => mapping.destination === "Company")
          ? mappings
          : [...mappings, companyMapping(nextId)],
    },
    Contact: {
      translationKey: "Contact",
      requiredFields: ["LastName"],
      createMappings: contactMappings,
      adaptMappings: (mappings) =>
        mappings.filter((mapping) => mapping.destination !== "Company"),
    },
  },
  topics: {
    Case: {
      defaultName: "salesforce.guided_sync.default_names.Case.topics",
      accessUrl: "/salesforce/admin/guided-sync/topic-access.json",
      scheduleLabel: "salesforce.guided_sync.case_schedule",
      scheduleHelp: "salesforce.guided_sync.case_schedule_help",
      convertLeadLabel: "salesforce.guided_sync.case_convert_lead",
      contactLabel: "salesforce.guided_sync.case_create_contact",
    },
  },
  pull: {
    metadataUrl: "/salesforce/admin/guided-sync/fields.json",
    fields: (result) => result.fields,
    objects: {
      Lead: {
        translationKey: "salesforce_lead",
        createMappings: () => [
          { source: "Name", destination: "name", policy: "keep" },
          { source: "Website", destination: "website", policy: "keep" },
        ],
      },
      Contact: {
        translationKey: "salesforce_contact",
        createMappings: () => [
          { source: "Name", destination: "name", policy: "keep" },
        ],
      },
    },
  },
};
