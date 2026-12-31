import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { longDate, relativeAge } from "discourse/lib/formatter";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export const CONFIGURATIONS_ROUTE =
  "adminPlugins.show.salesforce-configurations";
export const SEGMENTS_ROUTE = "adminPlugins.show.salesforce-segments";

export function loadConfigurations() {
  return ajax("/salesforce/admin/guided-sync/configurations.json");
}

export async function loadSegments() {
  const [result, segments] = await Promise.all([
    loadConfigurations(),
    ajax("/salesforce/admin/guided-sync/segments.json"),
  ]);
  return {
    ...result,
    segments: segments.segments,
    segmentConfigurations: segments.configurations,
    segmentProperties: segments.properties,
    segmentGroups: segments.groups,
    segmentCardTemplates: segments.card_templates,
  };
}

export function syncedStatus(time) {
  const date = new Date(time);
  return {
    label: i18n("salesforce.guided_sync.synced_at", {
      time: relativeAge(date),
    }),
    icon: "circle-check",
    type: "success",
    title: longDate(date),
  };
}

export function configurationPageType({ kind, direction }) {
  if (kind === "topics") {
    return "topics-push";
  }
  return direction === "inbound" ? "users-pull" : "users-push";
}

export function showProviderIcons(providers = [], rowProviders = []) {
  return (
    providers.length !== 1 ||
    rowProviders.some((provider) => provider !== providers[0].name)
  );
}

export function credentialsConfigured(providers = []) {
  return providers.some((provider) => provider.credentials_configured);
}

// Each CRM object can be pulled by one configuration.
export function pullTargetsWithStatus(pullTargets = [], records = []) {
  return pullTargets.map((target) => ({
    ...target,
    // A pull saved for a previous CRM account does not block one for the current account.
    configured: records.some(
      (record) =>
        record.direction === "inbound" &&
        !record.connection_changed &&
        record.provider === target.provider &&
        record.object === target.object
    ),
  }));
}

export class ConfigurationEditorRoute extends DiscourseRoute {
  @service router;

  listRoute = CONFIGURATIONS_ROUTE;

  async model(params) {
    const data = await this.load();
    const record = credentialsConfigured(data.providers)
      ? this.recordFor(data, params)
      : null;
    if (!record) {
      this.router.replaceWith(this.listRoute);
      return;
    }
    return { ...data, record };
  }

  load() {
    return loadConfigurations();
  }
}

export class SegmentEditorRoute extends ConfigurationEditorRoute {
  listRoute = SEGMENTS_ROUTE;

  load() {
    return loadSegments();
  }
}
