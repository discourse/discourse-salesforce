import Component from "@glimmer/component";
import { array } from "@ember/helper";
import { service } from "@ember/service";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";

export default class PostHubspotTicket extends Component {
  static shouldRender({ post }) {
    return post.post_number === 1;
  }

  @service capabilities;

  get ticket() {
    return this.args.post.topic?.hubspot_ticket;
  }

  get currentIndex() {
    return (
      this.ticket.stages?.findIndex(
        (stage) => stage.id === this.ticket.stage_id
      ) ?? -1
    );
  }

  get currentStage() {
    return this.ticket.stages?.[this.currentIndex];
  }

  get compact() {
    return this.ticket.stages.length > 4;
  }

  get position() {
    return this.currentIndex + 1;
  }

  get stages() {
    const current = this.currentIndex;
    return this.ticket.stages.map((stage, index) => ({
      label: stage.label,
      position: index + 1,
      reached: index <= current,
      current: index === current,
    }));
  }

  <template>
    {{#if this.ticket}}
      <aside
        class="hubspot-ticket"
        aria-busy={{@post.topic.hubspot_ticket_loading}}
      >
        <div class="hubspot-ticket__header">
          <span class="hubspot-ticket__title">
            {{dIcon "fab-hubspot"}}
            {{i18n "hubspot.ticket.title" id=this.ticket.id}}
          </span>
          <a
            class="hubspot-ticket__link"
            href={{this.ticket.url}}
            rel="noopener noreferrer"
            target="_blank"
          >
            {{i18n "hubspot.ticket.open"}}
            {{dIcon "up-right-from-square"}}
          </a>
        </div>
        {{#if this.ticket.missing}}
          <span role="status">{{i18n "hubspot.ticket.missing"}}</span>
        {{else if this.currentStage}}
          {{#if this.compact}}
            <div class="hubspot-ticket__progress" aria-hidden="true">
              {{#each this.stages as |stage|}}
                <span
                  class="hubspot-ticket__segment
                    {{if stage.reached 'is-reached'}}"
                >
                  {{#if this.capabilities.viewport.sm}}
                    <DTooltip
                      class="hubspot-ticket__segment-trigger"
                      @hoverGracePeriod={{150}}
                      @identifier="hubspot-ticket-stage"
                      @offset={{4}}
                      @triggers={{array "hover"}}
                      @untriggers={{array "hover"}}
                    >
                      <div class="hubspot-ticket__stage-preview">
                        <strong>{{stage.label}}</strong>
                        <span>{{i18n
                            "hubspot.ticket.position"
                            position=stage.position
                            total=this.ticket.stages.length
                          }}</span>
                      </div>
                    </DTooltip>
                  {{/if}}
                </span>
              {{/each}}
            </div>
            <details class="hubspot-ticket__pipeline">
              <summary class="hubspot-ticket__summary">
                <strong>{{this.currentStage.label}}</strong>
                <span class="hubspot-ticket__position">
                  {{#unless this.capabilities.viewport.sm}}
                    {{i18n
                      "hubspot.ticket.position"
                      position=this.position
                      total=this.ticket.stages.length
                    }}
                  {{/unless}}
                  {{dIcon "chevron-down"}}
                </span>
              </summary>
              <ol
                class="hubspot-ticket__list"
                aria-label={{i18n "hubspot.ticket.status"}}
              >
                {{#each this.stages as |stage|}}
                  <li
                    aria-current={{if stage.current "step"}}
                  >{{stage.label}}</li>
                {{/each}}
              </ol>
            </details>
          {{else}}
            <ol
              class="hubspot-ticket__stages"
              aria-label={{i18n "hubspot.ticket.status"}}
            >
              {{#each this.stages as |stage|}}
                <li
                  class="hubspot-ticket__stage
                    {{if stage.reached 'is-reached'}}"
                  aria-current={{if stage.current "step"}}
                >
                  {{stage.label}}
                </li>
              {{/each}}
            </ol>
          {{/if}}
        {{else}}
          <span>{{i18n "hubspot.ticket.unavailable"}}</span>
        {{/if}}
      </aside>
    {{/if}}
  </template>
}
