import { ConfigurationEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceConfigurationsUsersPushEditRoute extends ConfigurationEditorRoute {
  recordFor({ configurations }, { id }) {
    return configurations.find(
      (record) =>
        String(record.id) === id &&
        record.direction !== "inbound" &&
        record.kind !== "posts" &&
        record.kind !== "topics"
    );
  }
}
