import { withPluginApi } from "discourse/lib/plugin-api";

const CRM_SOURCE = "crm";
const OWNERS_ONLY = 4;

export default {
  name: "crm-new-group-defaults",

  initialize(container) {
    if (!container.lookup("service:current-user")?.admin) {
      return;
    }

    withPluginApi((api) => {
      api.modifyClass(
        "route:groups.new",
        (Superclass) =>
          class extends Superclass {
            model(params, transition) {
              const group = super.model(...arguments);
              if (transition?.to?.queryParams?.source === CRM_SOURCE) {
                group.setProperties({
                  visibility_level: OWNERS_ONLY,
                  members_visibility_level: OWNERS_ONLY,
                  public_admission: false,
                  allow_membership_requests: false,
                  crmPrivateDefault: true,
                });
              }
              return group;
            }
          }
      );
    });
  },
};
