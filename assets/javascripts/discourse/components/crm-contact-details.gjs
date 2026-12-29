import { concat } from "@ember/helper";
import { or } from "discourse/truth-helpers";
import DPill from "discourse/ui-kit/d-pill";
import dBoundAvatarTemplate from "discourse/ui-kit/helpers/d-bound-avatar-template";

function isEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function isUrl(value) {
  return /^https?:\/\/\S+$/i.test(value);
}

const CrmContactDetails = <template>
  <div class="crm-contact-info --details" ...attributes>
    <div class="crm-contact-info__header">
      {{dBoundAvatarTemplate @contact.avatar_template "medium"}}
      <div class="crm-contact-info__names">
        {{#if @contact.heading}}
          <div class="crm-contact-info__heading">{{@contact.heading}}</div>
        {{else if @preview}}
          <div
            class="crm-contact-info__placeholder --heading"
          >{{@contact.noData.heading}}</div>
        {{/if}}
        {{#if @contact.subheading}}
          <div
            class="crm-contact-info__subheading"
          >{{@contact.subheading}}</div>
        {{else if @preview}}
          <div
            class="crm-contact-info__placeholder --subheading"
          >{{@contact.noData.subheading}}</div>
        {{/if}}
      </div>
      {{#if @contact.highlight}}
        <DPill @label={{@contact.highlight}} @type="info" />
      {{else if @preview}}
        <div
          class="crm-contact-info__placeholder"
        >{{@contact.noData.highlight}}</div>
      {{/if}}
    </div>

    {{#if (or @contact.tags.length @contact.noData.tags.length)}}
      <div class="crm-contact-info__tags">
        {{#each @contact.tags as |tag|}}
          <DPill @label={{tag}} />
        {{/each}}
        {{#each @contact.noData.tags as |label|}}
          <div class="crm-contact-info__placeholder">{{label}}</div>
        {{/each}}
      </div>
    {{else if @preview}}
      <div class="crm-contact-info__tags">
        <div class="crm-contact-info__placeholder"></div>
        <div class="crm-contact-info__placeholder"></div>
        <div class="crm-contact-info__placeholder"></div>
      </div>
    {{/if}}

    {{#each @contact.sections key="@index" as |section|}}
      <div class="crm-contact-info__section">
        {{#if section.title}}
          <h3 class="crm-contact-info__title">{{section.title}}</h3>
        {{else if @preview}}
          <div class="crm-contact-info__placeholder --title"></div>
        {{/if}}
        {{#if section.fields.length}}
          <dl class="crm-contact-info__fields">
            {{#each section.fields as |field|}}
              <div class="crm-contact-info__field">
                <dt class="crm-contact-info__label">{{field.label}}</dt>
                <dd class="crm-contact-info__value">
                  {{#if (isEmail field.value)}}
                    <a href={{concat "mailto:" field.value}}>{{field.value}}</a>
                  {{else if (isUrl field.value)}}
                    <a
                      href={{field.value}}
                      rel="noopener noreferrer"
                      target="_blank"
                    >{{field.value}}</a>
                  {{else}}
                    <span>{{field.value}}</span>
                  {{/if}}
                </dd>
              </div>
            {{/each}}
          </dl>
        {{else if @preview}}
          <div class="crm-contact-info__placeholder --field"></div>
        {{/if}}
      </div>
    {{else}}
      {{#if @preview}}
        <div class="crm-contact-info__section">
          <div class="crm-contact-info__placeholder --title"></div>
          <div class="crm-contact-info__placeholder --field"></div>
          <div class="crm-contact-info__placeholder --field"></div>
          <div class="crm-contact-info__placeholder --field"></div>
        </div>
      {{/if}}
    {{/each}}
  </div>
</template>;

export default CrmContactDetails;
