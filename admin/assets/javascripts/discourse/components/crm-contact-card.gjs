import { or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DPill from "discourse/ui-kit/d-pill";
import { i18n } from "discourse-i18n";
import { providerLabel } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const CrmContactCard = <template>
  <div class="crm-contact-card" ...attributes>
    <div class="crm-contact-card__body">
      {{#if (or @card.heading @card.subheading @card.highlight)}}
        <div class="crm-contact-card__header">
          <div>
            {{#if @card.heading}}
              <div class="crm-contact-card__heading">{{@card.heading}}</div>
            {{/if}}
            {{#if @card.subheading}}
              <div
                class="crm-contact-card__subheading"
              >{{@card.subheading}}</div>
            {{/if}}
          </div>
          {{#if @card.highlight}}
            <DPill
              data-test-card-highlight
              @label={{@card.highlight}}
              @type="warning"
            />
          {{/if}}
        </div>
      {{/if}}
      {{#if @card.tags.length}}
        <div class="crm-contact-card__tags">
          {{#each @card.tags as |tag|}}
            <DPill @label={{tag}} />
          {{/each}}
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
      {{/if}}
    </div>
    <div class="crm-contact-card__footer" inert={{@preview}}>
      <DButton
        @display="link"
        @suffixIcon="up-right-from-square"
        @translatedLabel={{i18n
          "salesforce.crm_flair.open_in"
          provider=(providerLabel @card.provider)
        }}
      />
      <DButton
        class="btn-primary btn-small"
        @label="salesforce.card_templates.view_full_record"
      />
    </div>
  </div>
</template>;

export default CrmContactCard;
