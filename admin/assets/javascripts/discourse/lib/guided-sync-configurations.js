import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";

export const CONFIGURATIONS_ROUTE =
  "adminPlugins.show.salesforce-configurations";

export async function loadConfigurations(siteSettings) {
  const [result, segments] = await Promise.all([
    ajax("/salesforce/admin/guided-sync/configurations.json"),
    siteSettings.crm_segments_enabled
      ? ajax("/salesforce/admin/guided-sync/segments.json")
      : null,
  ]);
  return {
    ...result,
    segments: segments?.segments,
    segmentConfigurations: segments?.configurations,
    segmentProperties: segments?.properties,
    segmentGroups: segments?.groups,
    segmentCardTemplates: segments?.card_templates,
  };
}

export function configurationPageType({ kind, direction }) {
  if (kind === "topics") {
    return "topics-push";
  }
  return direction === "inbound" ? "users-pull" : "users-push";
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
  @service siteSettings;

  async model(params) {
    const data = await loadConfigurations(this.siteSettings);
    const record = credentialsConfigured(data.providers)
      ? this.recordFor(data, params)
      : null;
    if (!record) {
      this.router.replaceWith(CONFIGURATIONS_ROUTE);
      return;
    }
    return { ...data, record };
  }
}
