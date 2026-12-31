import Component from "@glimmer/component";
import { array, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { trackedObject } from "@ember/reactive/collections";
import { service } from "@ember/service";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import { extractError } from "discourse/lib/ajax-error";
import { relativeAge } from "discourse/lib/formatter";
import DPill from "discourse/ui-kit/d-pill";
import { i18n } from "discourse-i18n";
import CrmContactCard from "./crm-contact-card";
import CrmContactPanel from "./crm-contact-panel";

export default class CrmBadge extends Component {
  @service crmCardDetails;
  @service floatingSidePanel;
  @service toasts;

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
  prefetchDetails() {
    if (this.args.card.has_sections) {
      this.crmCardDetails.load(this.args.post);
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

    const model = trackedObject({
      ...this.args.card,
      avatar_template: this.args.post.avatar_template,
      loading: true,
      sections: [],
      synced: null,
    });
    this.floatingSidePanel.show(CrmContactPanel, { model });

    let details;
    try {
      details = await this.crmCardDetails.load(this.args.post);
    } catch (error) {
      if (this.floatingSidePanel.activePanel?.model === model) {
        this.floatingSidePanel.close();
      }
      this.toasts.error({ data: { message: extractError(error) } });
      return;
    }

    model.sections = details.sections;
    model.synced =
      details.synced_at &&
      i18n("salesforce.crm_card.synced", {
        when: relativeAge(new Date(details.synced_at), {
          format: "medium-with-ago",
          wrapInSpan: false,
        }),
      });
    model.loading = false;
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
      @onShow={{this.prefetchDetails}}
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
        <CrmContactCard
          @card={{@card}}
          @onViewDetails={{if @card.has_sections this.viewDetails}}
        />
      </:content>
    </DTooltip>
  </template>
}
