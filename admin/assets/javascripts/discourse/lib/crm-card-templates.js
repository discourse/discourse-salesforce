import { ajax } from "discourse/lib/ajax";
import { i18n } from "discourse-i18n";
import { fieldLoadError } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export const TEMPLATES_ROUTE = "adminPlugins.show.crm-card-templates";
export const MAX_TAGS = 5;
export const MAX_DETAILS = 4;

const DAY = 24 * 60 * 60 * 1000;

const EMPTY_CONTENT = {
  badge: null,
  heading: null,
  subheading: null,
  highlight: null,
  tags: [],
  details: [],
};

// Placeholder contacts and templates, reset on reload, until the server provides them.
// Values are keyed by lowercase field name, which Salesforce and HubSpot largely share.
const SAMPLE_CONTACTS = [
  {
    id: "sample-1",
    name: "Vanessa Neves",
    username: "vneves",
    avatar_template: "/letter_avatar_proxy/v4/letter/v/3ab097/{size}.png",
    checked: true,
    date: "2025-01-01",
    values: {
      name: "Vanessa Neves",
      "firstname+lastname": "Vanessa Neves",
      firstname: "Vanessa",
      lastname: "Neves",
      salutation: "Ms.",
      title: "Project Coordinator",
      jobtitle: "Project Coordinator",
      email: "vanessa@example.com",
      company: "Acme",
      website: "https://example.com",
      status: "Working",
      rating: "Hot",
      city: "Lisbon",
      country: "Portugal",
      numberofemployees: 250,
    },
  },
  {
    id: "sample-2",
    name: "Tomasz Lindqvist",
    username: "tlindqvist",
    avatar_template: "/letter_avatar_proxy/v4/letter/t/b487fb/{size}.png",
    checked: false,
    date: "2024-06-18",
    values: {
      name: "Tomasz Lindqvist",
      "firstname+lastname": "Tomasz Lindqvist",
      firstname: "Tomasz",
      lastname: "Lindqvist",
      salutation: "Mr.",
      title: "Support Engineer",
      jobtitle: "Support Engineer",
      email: "tomasz@example.com",
      company: "Globex",
      website: "https://example.org",
      status: "New",
      rating: "Cold",
      city: "Malmö",
      country: "Sweden",
      numberofemployees: 40,
    },
  },
];

let nextId = 2;
let templates;

export async function loadCardTemplates() {
  const { configurations, groups } = await ajax(
    "/salesforce/admin/guided-sync/configurations.json"
  );
  const sources = configurations
    .filter(
      (item) =>
        item.kind === "users" &&
        item.direction === "inbound" &&
        !item.connection_changed
    )
    .map(({ id, name, provider, object, mappings }) => ({
      id,
      name,
      provider,
      object,
      mappings,
      properties: [],
      contacts: SAMPLE_CONTACTS,
    }));
  if (!templates && sources.length) {
    templates = [sampleTemplate(sources[0])];
  }
  return {
    templates: structuredClone(templates ?? []).filter((template) =>
      sources.some(({ id }) => id === template.source_id)
    ),
    sources,
    groups,
  };
}

export async function withLoadedSource({ template, sources, ...data }) {
  const source = await loadSource(
    sources.find(({ id }) => id === template.source_id)
  );
  return {
    ...data,
    sources: sources.map((item) => (item.id === source.id ? source : item)),
    template: clearRemovedProperties(fillSample(template, source), source),
  };
}

function clearRemovedProperties(template, { error, properties }) {
  if (error) {
    return template;
  }
  const exists = (id) => properties.some((property) => property.id === id);
  const keep = (id) => (exists(id) ? id : null);

  return {
    ...template,
    badge: keep(template.badge),
    heading: keep(template.heading),
    subheading: keep(template.subheading),
    highlight: keep(template.highlight),
    tags: template.tags.filter(exists),
    details: template.details.map((detail) => ({
      ...detail,
      property: keep(detail.property),
    })),
  };
}

export async function loadSource(source) {
  try {
    const { fields } = await ajax(
      `/salesforce/admin/guided-sync/providers/${source.provider}/pull-fields.json`,
      { data: { object: source.object } }
    );
    return {
      ...source,
      error: null,
      loaded: true,
      properties: source.mappings
        .map((mapping) => fields.find((field) => field.name === mapping.source))
        .filter(Boolean)
        .map((field) => ({
          id: field.name,
          label: field.label || field.name,
          type: propertyType(field),
        })),
    };
  } catch (error) {
    return { ...source, error: fieldLoadError(error).message };
  }
}

function propertyType({ field_type, source_type }) {
  return source_type === "boolean" || field_type === "booleancheckbox"
    ? "checkbox"
    : source_type;
}

function sampleTemplate(source) {
  return {
    id: 1,
    name: "Support team card",
    source_id: source.id,
    group_ids: [3],
    ...emptyContent(),
    updated_at: new Date(Date.now() - 2 * DAY).toISOString(),
    sample: true,
  };
}

function fillSample({ sample, ...template }, source) {
  if (!sample) {
    return template;
  }
  const { properties } = source;
  const find = (...names) =>
    properties.find(({ id }) => names.includes(id.toLowerCase()))?.id ?? null;

  return {
    ...template,
    badge:
      find("status", "lifecyclestage") ??
      badgeProperties(source)[0]?.id ??
      null,
    heading: find("name", "firstname+lastname") ?? properties[0]?.id ?? null,
    subheading: find("title", "jobtitle"),
    tags: properties
      .slice(MAX_DETAILS, MAX_DETAILS + MAX_TAGS)
      .map(({ id }) => id),
    details: properties
      .slice(0, MAX_DETAILS)
      .map(({ id }) => ({ property: id })),
  };
}

export async function saveCardTemplate(id, form) {
  const template = {
    ...structuredClone(form),
    id: id ?? nextId++,
    updated_at: new Date().toISOString(),
  };
  templates = id
    ? templates.map((item) => (item.id === id ? template : item))
    : [...templates, template];
}

export async function deleteCardTemplate(id) {
  templates = templates.filter((item) => item.id !== id);
}

export function createCardTemplate(sourceId) {
  return { name: "", source_id: sourceId, group_ids: [], ...emptyContent() };
}

export function emptyContent() {
  return structuredClone(EMPTY_CONTENT);
}

export function badgeProperties({ properties }) {
  return properties.filter(({ type }) => type !== "checkbox");
}

export function contactCard(template, source, contact) {
  const find = (id) => source.properties.find((item) => item.id === id);
  const show = (id) => {
    const property = find(id);
    const value = sampleValue(contact, property);
    if (property?.type === "checkbox") {
      return value ? property.label : null;
    }
    return property ? detailValue(property, value) : null;
  };

  return {
    provider: source.provider,
    placeholders: {
      badge: !find(template.badge),
      heading: !find(template.heading),
      subheading: !find(template.subheading),
      highlight: !find(template.highlight),
      tags: !template.tags.some(find),
      details: !template.details.some(({ property }) => find(property)),
    },
    badge: show(template.badge),
    heading: show(template.heading),
    subheading: show(template.subheading),
    highlight: show(template.highlight),
    tags: template.tags.map(show).filter((value) => value !== null),
    details: template.details
      .filter((detail) => find(detail.property))
      .map((detail) => ({
        label: find(detail.property).label,
        value: detailValue(
          find(detail.property),
          sampleValue(contact, find(detail.property))
        ),
      })),
  };
}

function sampleValue(contact, property) {
  switch (property?.type) {
    case undefined:
      return null;
    case "checkbox":
      return contact.checked;
    case "date":
      return contact.date;
    default:
      return contact.values[property.id.toLowerCase()] ?? property.label;
  }
}

function detailValue({ type }, value) {
  if (type === "checkbox") {
    return i18n(value ? "yes_value" : "no_value");
  }
  return type === "date" ? moment(value).format("ll") : value;
}
