import Component from "@glimmer/component";
import { hash } from "@ember/helper";
import DPill from "discourse/ui-kit/d-pill";
import dBoundAvatarTemplate from "discourse/ui-kit/helpers/d-bound-avatar-template";
import DSelect from "discourse/ui-kit/select/d-select";
import { i18n } from "discourse-i18n";
import CrmContactCard from "discourse/plugins/discourse-salesforce/discourse/components/crm-contact-card";
import { contactCard } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

export default class CrmCardTemplatePreview extends Component {
  get contact() {
    const { contactId, source } = this.args;
    return (
      source.contacts.find((contact) => contact.id === contactId) ??
      source.contacts[0]
    );
  }

  <template>
    <div class="crm-card-template-preview" ...attributes>
      {{yield}}
      <div>{{i18n
          (if
            this.contact.example
            "salesforce.card_templates.preview_example"
            "salesforce.card_templates.preview_description"
          )
        }}</div>
      {{#let this.contact as |contact|}}
        {{#let (contactCard @template @source contact) as |card|}}
          {{#unless contact.example}}
            <DSelect
              @clearMode="never"
              @onChange={{@onChangeContact}}
              @options={{@source.contacts}}
              @texts={{hash
                ariaLabel=(i18n "salesforce.card_templates.preview_contact")
              }}
              @value={{contact.id}}
            />
          {{/unless}}
          <div class="crm-card-template-preview__poster">
            {{dBoundAvatarTemplate contact.avatar_template "small"}}
            <span
              class="crm-card-template-preview__username"
            >{{contact.username}}</span>
            {{#if card.badge}}
              <DPill
                data-test-preview-badge
                @label={{card.badge}}
                @type="info"
              />
            {{else}}
              <div
                class="crm-contact-card__placeholder"
              >{{card.noData.badge}}</div>
            {{/if}}
          </div>
          <CrmContactCard @card={{card}} @preview={{true}} />
        {{/let}}
      {{/let}}
    </div>
  </template>
}
