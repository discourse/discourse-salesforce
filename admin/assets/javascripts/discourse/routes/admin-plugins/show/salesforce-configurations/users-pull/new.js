import {
  ConfigurationEditorRoute,
  pullTargetsWithStatus,
} from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import { createPullConfiguration } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export default class SalesforceConfigurationsUsersPullNewRoute extends ConfigurationEditorRoute {
  recordFor({ pull_targets, configurations }) {
    const target = pullTargetsWithStatus(pull_targets, configurations).find(
      (item) => !item.configured
    );
    return target ? createPullConfiguration(target) : null;
  }
}
