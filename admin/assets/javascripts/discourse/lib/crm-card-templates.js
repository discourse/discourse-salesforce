import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";

const URL = "/salesforce/admin/guided-sync/card-templates";

export const TEMPLATES_ROUTE = "adminPlugins.show.crm-card-templates";
export const MAX_TAGS = 5;
export const MAX_DETAILS = 4;
export const MAX_NAME_LENGTH = 60;
export const MAX_SECTIONS = 10;
export const MAX_SECTION_FIELDS = 20;
export const MAX_SECTION_TITLE_LENGTH = 60;

const EMPTY_CONTENT = {
  badge: null,
  heading: null,
  subheading: null,
  highlight: null,
  tags: [],
  details: [],
  sections: [],
};

export async function loadCardTemplates() {
  const { card_templates, configurations, groups, properties } = await ajax(
    `${URL}.json`
  );
  const sources = cardSources(configurations, properties);
  return {
    templates: card_templates
      .filter((template) =>
        sources.some(({ id }) => id === template.configuration_id)
      )
      .map(cardTemplate),
    sources,
    groups,
  };
}

export function cardSources(configurations, properties) {
  return configurations.map(({ id, name, provider }) => {
    const pulled = properties.filter(
      (property) => property.configuration_id === id
    );
    const objects = new Set(pulled.map(({ object }) => object));
    return {
      id,
      name,
      provider,
      properties: pulled.map((property) => ({
        id: property.id,
        label: objects.size > 1 ? objectLabel(property) : property.label,
        cardLabel: property.label,
        type: property.type,
      })),
      contacts: [],
    };
  });
}

function objectLabel({ object, label }) {
  return i18n("salesforce.guided_sync.segments.property_option", {
    object: i18n(`salesforce.guided_sync.segments.objects.${object}`, {
      defaultValue: object,
    }),
    label,
  });
}

export function cardTemplate(template) {
  return {
    id: template.id,
    name: template.name,
    source_id: template.configuration_id,
    group_ids: template.group_ids,
    badge: template.badge_property,
    heading: template.heading_property,
    subheading: template.subheading_property,
    highlight: template.highlight_property,
    tags: template.tag_properties,
    details: template.details.map(({ property }) => property),
    sections: template.sections.map(({ title, fields }) => ({
      title,
      fields: fields.map(({ property }) => ({ property })),
    })),
    updated_at: template.updated_at,
    segment_count: template.segment_count,
    missing_properties: template.missing_properties,
  };
}

export async function withLoadedSource({ template, sources, ...data }) {
  const source = await loadSource(
    sources.find(({ id }) => id === template.source_id)
  );
  return {
    ...data,
    sources: sources.map((item) => (item.id === source.id ? source : item)),
    template,
  };
}

export async function loadSource(source) {
  try {
    const { samples } = await ajax(`${URL}/samples.json`, {
      data: { configuration_id: source.id },
    });
    return { ...source, error: null, loaded: true, contacts: samples };
  } catch (error) {
    return { ...source, error: extractError(error) };
  }
}

export function saveCardTemplate(id, form) {
  return ajax(`${URL}${id ? `/${id}` : ""}.json`, {
    type: id ? "PUT" : "POST",
    contentType: "application/json",
    data: JSON.stringify({
      configuration_id: form.source_id,
      name: form.name,
      group_ids: form.group_ids,
      badge_property: form.badge,
      heading_property: form.heading,
      subheading_property: form.subheading,
      highlight_property: form.highlight,
      tag_properties: form.tags,
      details: form.details.map((property) => ({ property })),
      sections: form.sections.map(({ title, fields }) => ({
        title: (title ?? "").trim(),
        fields: fields.map(({ property }) => ({ property })),
      })),
    }),
  });
}

export function deleteCardTemplate(id) {
  return ajax(`${URL}/${id}.json`, { type: "DELETE" });
}

export function createCardTemplate(sourceId) {
  return { name: "", source_id: sourceId, group_ids: [], ...emptyContent() };
}

export function emptyContent() {
  return structuredClone(EMPTY_CONTENT);
}

export function badgeProperties({ properties }) {
  return properties.filter(({ type }) => type !== "boolean");
}

export function withStored(options, source, value) {
  const stored = [value]
    .flat()
    .filter((id) => id && !options.some((option) => option.id === id));
  return stored.length
    ? [...options, ...stored.map((id) => storedProperty(id, source))]
    : options;
}

function storedProperty(id, { properties }) {
  return (
    properties.find((property) => property.id === id) ?? {
      id,
      label: i18n("salesforce.card_templates.missing_property", {
        property: propertyName(id),
      }),
    }
  );
}

export function propertyName(id) {
  return id.split(".").slice(1).join(".");
}

export function missingProperty(template, { properties }) {
  const missing = [
    template.badge,
    template.heading,
    template.subheading,
    template.highlight,
    ...template.tags,
    ...template.details,
    ...template.sections.flatMap(({ fields }) =>
      fields.map(({ property }) => property)
    ),
  ].find((id) => id && !properties.some((property) => property.id === id));
  return missing && propertyName(missing);
}

export function contactCard(
  template,
  source,
  contact,
  { showPlaceholders } = {}
) {
  const find = (id) => source.properties.find((item) => item.id === id);
  const show = (id) => (find(id) && contact?.values[id]) ?? null;
  const noData = (id) =>
    showPlaceholders && find(id) && !contact?.values[id] ? "-" : null;

  return {
    provider: source.provider,
    noData: {
      badge: noData(template.badge),
      heading: noData(template.heading),
      subheading: noData(template.subheading),
      highlight: noData(template.highlight),
      tags: template.tags.map(noData).filter(Boolean),
    },
    badge: show(template.badge),
    heading: show(template.heading),
    subheading: show(template.subheading),
    highlight: show(template.highlight),
    tags: template.tags.map(show).filter((value) => value !== null),
    details: detailRows(template.details, source, contact, showPlaceholders),
  };
}

function detailRows(ids, source, contact, showPlaceholders) {
  return ids
    .map((id) => ({
      property: source.properties.find((property) => property.id === id),
      value: contact?.detail_values[id] ?? (showPlaceholders ? "-" : null),
    }))
    .filter(({ property, value }) => property && value !== null)
    .map(({ property, value }) => ({ label: property.cardLabel, value }));
}

export function contactDetails(
  template,
  source,
  contact,
  { showPlaceholders } = {}
) {
  return {
    ...contactCard(template, source, contact, { showPlaceholders }),
    avatar_template: contact?.avatar_template,
    sections: template.sections
      .map(({ title, fields }) => ({
        title,
        fields: detailRows(
          fields.map(({ property }) => property),
          source,
          contact,
          showPlaceholders
        ),
      }))
      .filter(({ fields }) => showPlaceholders || fields.length),
  };
}
