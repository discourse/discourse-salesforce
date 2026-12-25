import { extractErrorInfo } from "discourse/lib/ajax-error";
import I18n, { i18n } from "discourse-i18n";
import hubspot from "discourse/plugins/discourse-salesforce/discourse/lib/hubspot/sync-provider";
import salesforce from "discourse/plugins/discourse-salesforce/discourse/lib/salesforce/sync-provider";

const providers = new Map();

export function fieldLoadError(error) {
  const info = extractErrorInfo(
    error,
    i18n("salesforce.guided_sync.fields_failed")
  );
  return {
    message: info.message,
    help: error?.jqXHR?.responseJSON?.permission_help,
  };
}

export function registerSyncProvider(id, definition) {
  if (providers.has(id) && providers.get(id) !== definition) {
    throw new Error(`CRM provider already registered: ${id}`);
  }
  providers.set(id, definition);
}

registerSyncProvider("salesforce", salesforce);
registerSyncProvider("hubspot", hubspot);

export function providerOptions() {
  return Array.from(providers, ([id, { name }]) => ({ id, name }));
}

export function providerLabel(id) {
  return providers.get(id)?.name ?? id;
}

export function providerIcon(id) {
  return providers.get(id)?.icon;
}

export function objectIcon(provider, object) {
  return providers.get(provider)?.objectIcons?.[object] ?? "cube";
}

export function guidedSyncEnabled(siteSettings) {
  return (
    siteSettings.enable_guided_sync_configuration &&
    Array.from(providers.values()).some(
      ({ enabledSetting }) => siteSettings[enabledSetting]
    )
  );
}

export function topicTarget({ provider, object }) {
  return providers.get(provider)?.topics?.[object];
}

export function outboundTarget(provider, object) {
  const definition = providers.get(provider);
  return { ...definition, ...definition.targets[object] };
}

export const USER_SYNC_SOURCES = [
  { id: "first", type: "text" },
  { id: "last", type: "text" },
  { id: "profile", type: "text" },
  { id: "bio", type: "text" },
  { id: "website", type: "text" },
  { id: "posts", type: "number", group: "activity" },
  { id: "posts30", type: "number", group: "activity" },
  { id: "posts_read", type: "number", group: "activity" },
  { id: "posts_read30", type: "number", group: "activity" },
  { id: "likes_given", type: "number", group: "activity" },
  { id: "likes_given30", type: "number", group: "activity" },
  { id: "likes_received", type: "number", group: "activity" },
  { id: "trust", type: "number" },
  { id: "groups", type: "text" },
  { id: "first_seen", type: "date", group: "activity" },
  { id: "seen", type: "date", group: "activity" },
  { id: "static", type: "text", group: "values" },
];

export function targetLabel(provider, object) {
  const definition = providers.get(provider);
  const translationKey = definition?.targets?.[object]?.translationKey;
  if (!translationKey) {
    return `${definition?.name || provider} - ${object}`;
  }
  return i18n(`salesforce.guided_sync.targets.${provider}.${translationKey}`);
}

export function objectLabel(provider, object) {
  const key = `salesforce.guided_sync.object_names.${provider}.${object}`;
  return I18n.lookup(key)
    ? i18n(key)
    : i18n("salesforce.guided_sync.object_name_fallback", {
        object,
        provider: providerLabel(provider),
      });
}

export function createTopicConfiguration(target) {
  return {
    provider: target.provider,
    direction: "outbound",
    object: target.object,
    kind: "topics",
    name: i18n(topicTarget(target).defaultName),
    tags: [],
    category_ids: [],
    create_contact: false,
    backfill: false,
    schedule: "manual",
  };
}

export function createSyncConfiguration(
  target = { provider: "salesforce", object: "Lead" }
) {
  return {
    direction: "outbound",
    kind: "users",
    group_ids: [],
    groups: [],
    provider: target.provider,
    object: target.object,
    schedule: "daily",
    backfill: true,
    mappings: outboundTarget(target.provider, target.object).createMappings(),
  };
}

export function pullTarget(provider, object) {
  const definition = providers.get(provider);
  return {
    name: definition.name,
    emailField: definition.emailField,
    ...definition.pull,
    ...definition.pull.objects[object],
  };
}

export function pullTargetLabel(provider, object) {
  const translationKey =
    providers.get(provider)?.pull?.objects?.[object]?.translationKey;
  return translationKey
    ? i18n(`salesforce.guided_sync.pull_objects.${translationKey}`)
    : `${providerLabel(provider)} - ${object}`;
}

export function createPullConfiguration(
  target = { provider: "hubspot", object: "contact" }
) {
  return {
    provider: target.provider,
    direction: "inbound",
    kind: pullTarget(target.provider, target.object).kind || "users",
    object: target.object,
    schedule: "daily",
    backfill: true,
    mappings: pullTarget(target.provider, target.object)
      .createMappings()
      .map((mapping, index) => ({
        id: index + 1,
        object: target.object,
        ...mapping,
      })),
  };
}

// A save the server refused because of one submitted mapping, such as a sync loop.
export function mappingSaveError(error) {
  const body = error?.jqXHR?.responseJSON;
  if (
    body?.error_type !== "invalid_mapping" ||
    !Number.isInteger(body.mapping_index)
  ) {
    return null;
  }
  return { index: body.mapping_index, message: body.errors?.[0] };
}

// Picking a value another row already uses moves it here; `moved` names the emptied property.
export function updateMapping(
  configuration,
  index,
  property,
  value,
  uniqueProperties = ["destination"]
) {
  return configuration.mappings.map((mapping, mappingIndex) => {
    if (mappingIndex === index) {
      return { ...mapping, [property]: value, moved: false };
    }
    if (
      uniqueProperties.includes(property) &&
      value &&
      mapping[property] === value
    ) {
      return { ...mapping, [property]: "", moved: property };
    }
    return mapping;
  });
}
