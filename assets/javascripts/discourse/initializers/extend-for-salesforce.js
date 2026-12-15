import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { withPluginApi } from "discourse/lib/plugin-api";
import { i18n } from "discourse-i18n";
import PostSalesforceCase from "../components/post-salesforce-case";

export function updateSalesforcePersonFields(topic, message) {
  topic.postStream.posts.forEach((post) => {
    if (
      post.user_id === message.user_id &&
      (message.expected_value === undefined ||
        post.user_custom_fields?.[message.field] === message.expected_value)
    ) {
      post.user_custom_fields = {
        ...(post.user_custom_fields || {}),
        [message.field]: message.value,
      };
    }
  });
}

async function createPerson(type, post, toasts) {
  post.set("flair_url", "loading spinner");

  try {
    await ajax(`/salesforce/persons/create`, {
      type: "POST",
      data: { type, user_id: post.user_id, post_id: post.id },
    });
    post.set("flair_url", "fab-salesforce");
    toasts.success({
      data: {
        message: i18n(`salesforce.${type}.create_success`),
      },
    });
  } catch (error) {
    popupAjaxError(error);
  }
}

async function unlinkPerson(type, post, dialog, toasts) {
  const field = `salesforce_${type}_id`;
  const expectedId = post.user_custom_fields[field];
  const confirmed = await dialog.confirm({
    message: i18n(`salesforce.${type}.unlink_confirmation`, {
      id: expectedId,
      username: post.username,
    }),
    confirmButtonLabel: `salesforce.${type}.unlink`,
  });
  if (!confirmed) {
    return;
  }

  try {
    await ajax(`/salesforce/persons/${type}`, {
      type: "DELETE",
      data: {
        user_id: post.user_id,
        post_id: post.id,
        [`expected_${type}_id`]: expectedId,
      },
    });
    updateSalesforcePersonFields(post.topic, {
      user_id: post.user_id,
      field,
      value: null,
      expected_value: expectedId,
    });
    await post.topic.postStream.refresh({ forceLoad: true });
    toasts.success({
      data: { message: i18n(`salesforce.${type}.unlink_success`) },
    });
  } catch (error) {
    popupAjaxError(error);
  }
}

async function unlinkCase(topic, dialog, toasts) {
  const caseId = topic.salesforce_case.id;
  const confirmed = await dialog.confirm({
    message: i18n("salesforce.case.unlink_confirmation", {
      number: topic.salesforce_case.number,
    }),
    confirmButtonLabel: "salesforce.case.unlink",
  });
  if (!confirmed) {
    return;
  }

  topic.salesforce_case_loading = true;
  try {
    await ajax(`/salesforce/cases/${caseId}`, { type: "DELETE" });
    topic.salesforce_case = null;
    toasts.success({
      data: { message: i18n("salesforce.case.unlink_success") },
    });
  } catch (error) {
    popupAjaxError(error);
  } finally {
    topic.salesforce_case_loading = false;
  }
}

function initializeWithApi(api, container) {
  if (!container.lookup("service:site-settings").salesforce_enabled) {
    return;
  }
  const currentUser = api.getCurrentUser();
  const isStaff = currentUser?.staff;

  if (isStaff) {
    const siteSettings = container.lookup("service:site-settings");
    const toasts = container.lookup("service:toasts");
    const salesforceUrl = siteSettings.salesforce_instance_url;

    if (siteSettings.salesforce_leads_enabled) {
      api.addPostAdminMenuButton(() => {
        return {
          icon: "user-plus",
          label: "salesforce.lead.create",
          action: async (post) => {
            await createPerson("lead", post, toasts);
          },
          className: "create-lead",
        };
      });
    }

    api.addPostAdminMenuButton((post) => {
      if (post.user_custom_fields?.salesforce_contact_id) {
        return;
      }

      return {
        icon: "address-card",
        label: "salesforce.contact.create",
        action: async () => {
          await createPerson("contact", post, toasts);
        },
        className: "create-contact",
      };
    });

    api.addPostAdminMenuButton((post) => {
      const groups =
        siteSettings.salesforce_contact_unlink_allowed_groups.split("|");
      const canUnlinkContact =
        (currentUser.admin && groups.includes("admins")) ||
        (currentUser.moderator && groups.includes("moderators"));
      if (
        !canUnlinkContact ||
        !post.user_custom_fields?.salesforce_contact_id
      ) {
        return;
      }

      return {
        icon: "link-slash",
        label: "salesforce.contact.unlink",
        className: "unlink-salesforce-contact",
        action: () =>
          unlinkPerson(
            "contact",
            post,
            container.lookup("service:dialog"),
            toasts
          ),
      };
    });

    if (currentUser.admin) {
      api.addPostAdminMenuButton((post) => {
        if (post.user_custom_fields?.salesforce_lead_id) {
          return {
            icon: "link-slash",
            label: "salesforce.lead.unlink",
            className: "unlink-salesforce-lead",
            action: () =>
              unlinkPerson(
                "lead",
                post,
                container.lookup("service:dialog"),
                toasts
              ),
          };
        }
      });
    }

    api.addPosterIcon((cfs) => {
      if (cfs.salesforce_lead_id) {
        return {
          icon: "user-plus",
          className: "salesforce-lead",
          title: i18n("salesforce.poster_icon.lead.title"),
          url: `${salesforceUrl}/${cfs.salesforce_lead_id}`,
        };
      }
    });

    api.addPosterIcon((cfs) => {
      if (cfs.salesforce_contact_id) {
        return {
          icon: "address-card",
          className: "salesforce-contact",
          title: i18n("salesforce.poster_icon.contact.title"),
          url: `${salesforceUrl}/${cfs.salesforce_contact_id}`,
        };
      }
    });

    api.registerCustomPostMessageCallback(
      "salesforce_person_synced",
      (controller, message) => {
        updateSalesforcePersonFields(controller.model, message);
      }
    );

    customizePost(api);

    api.addTopicAdminMenuButton((topic) => {
      if (
        currentUser.admin ||
        (currentUser.moderator &&
          siteSettings.salesforce_allow_moderators_to_create_cases)
      ) {
        return {
          className: "topic-admin-salesforce-case",
          icon: "briefcase",
          label: topic.salesforce_case
            ? "topic.actions.sync_salesforce_case"
            : "topic.actions.create_salesforce_case",
          action: async () => {
            topic.get("postStream.posts").find((p) => p.post_number === 1);

            topic.salesforce_case_loading = true;

            try {
              const data = await ajax(`/salesforce/cases/sync`, {
                type: "POST",
                data: { topic_id: topic.id },
              });
              topic.salesforce_case = data["case"];
            } catch (error) {
              popupAjaxError(error);
            } finally {
              topic.salesforce_case_loading = false;
            }
          },
        };
      }
    });

    api.addTopicAdminMenuButton((topic) => {
      if (!topic?.salesforce_case || !topic.can_unlink_salesforce_case) {
        return;
      }

      return {
        icon: "link-slash",
        label: "salesforce.case.unlink",
        className: "unlink-salesforce-case",
        action: () =>
          unlinkCase(topic, container.lookup("service:dialog"), toasts),
      };
    });
  }
}

function customizePost(api) {
  api.addModelField("topic", "can_unlink_salesforce_case");
  api.addModelField("topic", "salesforce_case_loading");
  api.addModelField("topic", "salesforce_case");

  api.renderAfterWrapperOutlet("post-content-cooked-html", PostSalesforceCase);
}

export default {
  name: "extend-for-salesforce",
  initialize(container) {
    withPluginApi((api) => initializeWithApi(api, container));
  },
};
