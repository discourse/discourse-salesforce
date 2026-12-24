import GuidedSyncRoute from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-route";

export default class CrmCardTemplatesRoute extends GuidedSyncRoute {
  beforeModel() {
    if (!this.siteSettings.crm_segments_enabled) {
      return this.router.replaceWith("adminPlugins.show.settings");
    }
    return super.beforeModel(...arguments);
  }
}
