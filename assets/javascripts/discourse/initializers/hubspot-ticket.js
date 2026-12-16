import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { apiInitializer } from "discourse/lib/api";
import { i18n } from "discourse-i18n";
import PostHubspotTicket from "../components/post-hubspot-ticket";

export default apiInitializer((api) => {
  const user = api.getCurrentUser();
  if (
    !user?.staff ||
    !api.container.lookup("service:site-settings").hubspot_enabled
  ) {
    return;
  }

  api.addModelField("topic", "hubspot_ticket");
  api.addModelField("topic", "hubspot_ticket_loading");
  api.renderAfterWrapperOutlet("post-content-cooked-html", PostHubspotTicket);

  if (!user.admin) {
    return;
  }

  api.addTopicAdminMenuButton((topic) => {
    if (!topic?.hubspot_ticket || topic.hubspot_ticket_loading) {
      return;
    }

    return {
      className: "topic-admin-hubspot-ticket",
      icon: "fab-hubspot",
      label: "hubspot.ticket.sync",
      action: async () => {
        topic.hubspot_ticket_loading = true;
        try {
          const { ticket } = await ajax("/salesforce/hubspot/tickets/sync", {
            type: "POST",
            data: { topic_id: topic.id },
          });
          topic.hubspot_ticket = ticket;
          if (ticket.missing) {
            return;
          }
          api.container.lookup("service:toasts").success({
            data: { message: i18n("hubspot.ticket.synced") },
          });
        } catch (error) {
          popupAjaxError(error);
        } finally {
          topic.hubspot_ticket_loading = false;
        }
      },
    };
  });

  api.addTopicAdminMenuButton((topic) => {
    if (!topic?.hubspot_ticket?.missing || topic.hubspot_ticket_loading) {
      return;
    }

    return {
      className: "unlink-hubspot-ticket",
      icon: "link-slash",
      label: "hubspot.ticket.unlink",
      action: async () => {
        const { id, account } = topic.hubspot_ticket;
        const confirmed = await api.container.lookup("service:dialog").confirm({
          message: i18n("hubspot.ticket.unlink_confirmation", { id }),
          confirmButtonLabel: "hubspot.ticket.unlink",
        });
        if (!confirmed) {
          return;
        }

        topic.hubspot_ticket_loading = true;
        try {
          await ajax(`/salesforce/hubspot/tickets/${id}`, {
            type: "DELETE",
            data: { topic_id: topic.id, account },
          });
          topic.hubspot_ticket = null;
          api.container.lookup("service:toasts").success({
            data: { message: i18n("hubspot.ticket.unlinked") },
          });
        } catch (error) {
          popupAjaxError(error);
        } finally {
          topic.hubspot_ticket_loading = false;
        }
      },
    };
  });
});
