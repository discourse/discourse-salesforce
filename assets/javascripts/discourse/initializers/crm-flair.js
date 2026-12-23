import { withPluginApi } from "discourse/lib/plugin-api";
import CrmPostFlair from "../components/crm-post-flair";

export default {
  name: "crm-flair",

  initialize() {
    withPluginApi((api) => {
      api.addTrackedPostProperties("crm_flair");
      api.renderAfterWrapperOutlet("post-meta-data-poster-name", CrmPostFlair);
    });
  },
};
