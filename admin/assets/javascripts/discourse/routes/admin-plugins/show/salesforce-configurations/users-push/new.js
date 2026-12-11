import { ConfigurationEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import { createSyncConfiguration } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export default class SalesforceConfigurationsUsersPushNewRoute extends ConfigurationEditorRoute {
  recordFor({ targets }) {
    return targets?.length ? createSyncConfiguration(targets[0]) : null;
  }
}
