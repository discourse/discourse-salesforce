import Component from "@glimmer/component";
import { i18n } from "discourse-i18n";
import CrmStatusCard from "./crm-status-card";

export default class PostHubspotTicket extends Component {
  static shouldRender({ post }) {
    return post.post_number === 1;
  }

  get ticket() {
    return this.args.post.topic?.hubspot_ticket;
  }

  <template>
    {{#if this.ticket}}
      <CrmStatusCard
        class="hubspot-ticket"
        aria-busy={{@post.topic.hubspot_ticket_loading}}
        @icon="fab-hubspot"
        @url={{this.ticket.url}}
        @openLabel={{i18n "hubspot.ticket.open"}}
        @statusLabel={{i18n "hubspot.ticket.status"}}
        @stages={{this.ticket.stages}}
        @currentId={{this.ticket.stage_id}}
      >
        <:title>{{i18n "hubspot.ticket.title" id=this.ticket.id}}</:title>
        <:fallback>
          {{#if this.ticket.missing}}
            <span role="status">{{i18n "hubspot.ticket.missing"}}</span>
          {{else}}
            <span>{{i18n "hubspot.ticket.unavailable"}}</span>
          {{/if}}
        </:fallback>
      </CrmStatusCard>
    {{/if}}
  </template>
}
