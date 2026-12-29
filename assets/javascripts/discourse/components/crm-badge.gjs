import Component from "@glimmer/component";
import { array, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import DPill from "discourse/ui-kit/d-pill";
import CrmContactCard from "./crm-contact-card";
import CrmContactPanel from "./crm-contact-panel";

// TODO: REMOVE BEFORE MERGING. Fake data, the same for every contact. Replace it
// with the template's sections and the synced record from the server.
function stubContactDetails(card, post) {
  return {
    ...card,
    avatar_template: post.avatar_template,
    synced: "Synced 2 hours ago",
    sections: [
      {
        title: "Account",
        fields: [
          { label: "Plan", value: "Enterprise Plus (Annual)" },
          { label: "User type", value: "Paid user" },
          { label: "Billing owner", value: "Yes" },
          { label: "Deactivated", value: "No" },
          { label: "CRM user ID", value: "11111111111" },
          { label: "Email", value: "vneves@example.com" },
        ],
      },
      {
        title: "Role",
        fields: [
          { label: "Title", value: "Project Coordinator" },
          { label: "Department", value: "Marketing" },
          { label: "Seniority", value: "Manager" },
          { label: "Admin", value: "Yes" },
        ],
      },
      {
        title: "Region and lifecycle",
        fields: [
          { label: "Sales region", value: "AMER" },
          { label: "Claimed", value: "Jan 1, 2025" },
        ],
      },
    ],
  };
}

export default class CrmBadge extends Component {
  @service floatingSidePanel;

  #openedFromKeyboard = false;
  #tooltip;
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
  registerTooltip(tooltip) {
    this.#tooltip = tooltip;
  }

  @action
  restoreFocus() {
    if (this.#openedFromKeyboard && document.activeElement === document.body) {
      this.#trigger.focus();
    }
    this.#openedFromKeyboard = false;
  }

  @action
  async viewDetails() {
    await this.#tooltip.close();
    this.#tooltip.trigger.focus({ preventScroll: true });
    this.floatingSidePanel.show(CrmContactPanel, {
      model: stubContactDetails(this.args.card, this.args.post),
    });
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
      @onRegisterApi={{this.registerTooltip}}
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
        <CrmContactCard @card={{@card}} @onViewDetails={{this.viewDetails}} />
      </:content>
    </DTooltip>
  </template>
}
