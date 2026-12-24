import Component from "@glimmer/component";
import { array, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import DPill from "discourse/ui-kit/d-pill";
import CrmContactCard from "./crm-contact-card";

export default class CrmBadge extends Component {
  #openedFromKeyboard = false;
  #trigger;

  @action
  keepFocus(event) {
    event.preventDefault();
  }

  @action
  openFromKeyboard(event) {
    if (event.key === "Enter" || event.key === " ") {
      event.preventDefault();
      this.#openedFromKeyboard = true;
      this.#trigger = event.currentTarget;
      event.currentTarget.click();
    }
  }

  @action
  restoreFocus() {
    if (this.#openedFromKeyboard && document.activeElement === document.body) {
      this.#trigger.focus();
    }
    this.#openedFromKeyboard = false;
  }

  <template>
    <DTooltip
      class="crm-badge-trigger"
      data-test-crm-badge
      tabindex="0"
      @arrow={{false}}
      @hoverGracePeriod={{150}}
      @identifier="crm-card"
      @interactive={{true}}
      @onClose={{this.restoreFocus}}
      @untriggers={{hash mobile=(array "click") desktop=(array "hover")}}
      ...attributes
      {{on "keydown" this.openFromKeyboard}}
      {{! template-lint-disable no-pointer-down-event-binding }}
      {{on "mousedown" this.keepFocus}}
    >
      <:trigger>
        <DPill @label={{@card.badge}} @type="info" />
      </:trigger>
      <:content>
        <CrmContactCard @card={{@card}} />
      </:content>
    </DTooltip>
  </template>
}
