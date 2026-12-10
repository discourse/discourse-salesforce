import { service } from "@ember/service";
import DiscourseRoute from "discourse/routes/discourse";
import { loadConfigurations } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceConfigurationsIndexRoute extends DiscourseRoute {
  @service siteSettings;

  model() {
    return loadConfigurations(this.siteSettings);
  }
}
