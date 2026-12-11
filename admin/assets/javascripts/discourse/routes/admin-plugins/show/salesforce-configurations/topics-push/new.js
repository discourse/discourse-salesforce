import { ConfigurationEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import { createTopicConfiguration } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export default class SalesforceConfigurationsTopicsPushNewRoute extends ConfigurationEditorRoute {
  recordFor({ topic_targets }) {
    return topic_targets?.length
      ? createTopicConfiguration(topic_targets[0])
      : null;
  }
}
