import { or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DPill from "discourse/ui-kit/d-pill";
import { i18n } from "discourse-i18n";
import { providerLabel } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const CrmContactCard = <template>
  <div class="crm-contact-card" ...attributes>
    <div class="crm-contact-card__body">
      <div class="crm-contact-card__header">
        <div>
          {{#if @card.heading}}
            <div class="crm-contact-card__heading">{{@card.heading}}</div>
          {{else if @preview}}
            <div
              class="crm-contact-card__placeholder --heading"
            >{{@card.noData.heading}}</div>
          {{/if}}
          {{#if @card.subheading}}
            <div class="crm-contact-card__subheading">{{@card.subheading}}</div>
          {{else if @preview}}
            <div
              class="crm-contact-card__placeholder --subheading"
            >{{@card.noData.subheading}}</div>
          {{/if}}
        </div>
        {{#if @card.highlight}}
          <DPill
            data-test-card-highlight
            @label={{@card.highlight}}
            @type="info"
          />
        {{else if @preview}}
          <div
            class="crm-contact-card__placeholder"
          >{{@card.noData.highlight}}</div>
        {{/if}}
      </div>
      {{#if (or @card.tags.length @card.noData.tags.length)}}
        <div class="crm-contact-card__tags">
          {{#each @card.tags as |tag|}}
            <DPill @label={{tag}} />
          {{/each}}
          {{#each @card.noData.tags as |label|}}
            <div class="crm-contact-card__placeholder">{{label}}</div>
          {{/each}}
        </div>
      {{else if @preview}}
        <div class="crm-contact-card__tags">
          <div class="crm-contact-card__placeholder"></div>
          <div class="crm-contact-card__placeholder"></div>
          <div class="crm-contact-card__placeholder"></div>
        </div>
      {{/if}}
      {{#if @card.details.length}}
        <dl class="crm-contact-card__details">
          {{#each @card.details as |detail|}}
            <div>
              <dt class="crm-contact-card__label">{{detail.label}}</dt>
              <dd class="crm-contact-card__value">{{detail.value}}</dd>
            </div>
          {{/each}}
        </dl>
      {{else if @preview}}
        <div class="crm-contact-card__details">
          <div class="crm-contact-card__placeholder"></div>
          <div class="crm-contact-card__placeholder"></div>
          <div class="crm-contact-card__placeholder"></div>
          <div class="crm-contact-card__placeholder"></div>
        </div>
      {{/if}}
    </div>
    <div class="crm-contact-card__footer">
      <DButton
        inert={{@preview}}
        rel="noopener noreferrer"
        target="_blank"
        @display="link"
        @href={{@card.url}}
        @suffixIcon="up-right-from-square"
        @translatedLabel={{i18n
          "salesforce.crm_card.open_in"
          provider=(providerLabel @card.provider)
        }}
      />
      {{#if @preview}}
        <DButton
          class="btn-primary btn-small"
          @action={{@onViewDetails}}
          @label="salesforce.card_templates.view_all_details"
        />
      {{/if}}
    </div>
  </div>
</template>;

export default CrmContactCard;
