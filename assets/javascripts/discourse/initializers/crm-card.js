import { withPluginApi } from "discourse/lib/plugin-api";
import CrmPostBadge from "../components/crm-post-badge";

export default {
  name: "crm-card",

  initialize(container) {
    const siteSettings = container.lookup("service:site-settings");
    if (!siteSettings.crm_segments_enabled) {
      return;
    }

    withPluginApi((api) => {
      api.addTrackedPostProperties("crm_card");
      api.renderAfterWrapperOutlet("post-meta-data-poster-name", CrmPostBadge);
    });
  },
};
