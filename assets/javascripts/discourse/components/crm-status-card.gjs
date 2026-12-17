import Component from "@glimmer/component";
import { array } from "@ember/helper";
import { service } from "@ember/service";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import dConcatClass from "discourse/ui-kit/helpers/d-concat-class";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";

export default class CrmStatusCard extends Component {
  @service capabilities;

  get currentIndex() {
    return (
      this.args.stages?.findIndex(
        (stage) => stage.id === this.args.currentId
      ) ?? -1
    );
  }

  get currentStage() {
    return this.args.stages?.[this.currentIndex];
  }

  get compact() {
    return this.args.stages.length > 4;
  }

  get position() {
    return this.currentIndex + 1;
  }

  get stages() {
    const current = this.currentIndex;
    return this.args.stages.map((stage, index) => ({
      label: stage.label,
      position: index + 1,
      reached: index <= current,
      current: index === current,
    }));
  }

  <template>
    <aside class="crm-status" ...attributes>
      <div class="crm-status__header">
        <span class="crm-status__title">
          {{dIcon @icon}}
          {{yield to="title"}}
        </span>
        <a
          class="crm-status__link"
          href={{@url}}
          rel="noopener noreferrer"
          target="_blank"
        >
          {{@openLabel}}
          {{dIcon "up-right-from-square"}}
        </a>
      </div>
      {{#if (has-block "status")}}
        {{yield this.currentStage to="status"}}
      {{/if}}
      {{#if this.currentStage}}
        {{#if this.compact}}
          <div class="crm-status__progress" aria-hidden="true">
            {{#each this.stages as |stage|}}
              <span
                class={{dConcatClass
                  "crm-status__segment"
                  (if stage.reached "is-reached")
                }}
              >
                {{#if this.capabilities.viewport.sm}}
                  <DTooltip
                    class="crm-status__segment-trigger"
                    @hoverGracePeriod={{150}}
                    @identifier="crm-status-stage"
                    @offset={{4}}
                    @triggers={{array "hover"}}
                    @untriggers={{array "hover"}}
                  >
                    <div class="crm-status__stage-preview">
                      <strong>{{stage.label}}</strong>
                      <span>{{i18n
                          "crm.stage_position"
                          position=stage.position
                          total=@stages.length
                        }}</span>
                    </div>
                  </DTooltip>
                {{/if}}
              </span>
            {{/each}}
          </div>
          <details class="crm-status__pipeline">
            <summary class="crm-status__summary">
              <strong>{{this.currentStage.label}}</strong>
              <span class="crm-status__position">
                {{#unless this.capabilities.viewport.sm}}
                  {{i18n
                    "crm.stage_position"
                    position=this.position
                    total=@stages.length
                  }}
                {{/unless}}
                {{dIcon "chevron-down"}}
              </span>
            </summary>
            <ol class="crm-status__list" aria-label={{@statusLabel}}>
              {{#each this.stages as |stage|}}
                <li
                  aria-current={{if stage.current "step"}}
                >{{stage.label}}</li>
              {{/each}}
            </ol>
          </details>
        {{else}}
          <ol class="crm-status__stages" aria-label={{@statusLabel}}>
            {{#each this.stages as |stage|}}
              <li
                class={{dConcatClass
                  "crm-status__stage"
                  (if stage.reached "is-reached")
                }}
                aria-current={{if stage.current "step"}}
              >
                {{stage.label}}
              </li>
            {{/each}}
          </ol>
        {{/if}}
      {{else if (has-block "fallback")}}
        {{yield to="fallback"}}
      {{/if}}
    </aside>
  </template>
}
