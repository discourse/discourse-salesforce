import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { action } from "@ember/object";
import DPill from "discourse/ui-kit/d-pill";
import DTabs from "discourse/ui-kit/d-tabs";
import dBoundAvatarTemplate from "discourse/ui-kit/helpers/d-bound-avatar-template";
import DSelect from "discourse/ui-kit/select/d-select";
import { i18n } from "discourse-i18n";
import CrmContactCard from "discourse/plugins/discourse-salesforce/discourse/components/crm-contact-card";
import CrmContactDetails from "discourse/plugins/discourse-salesforce/discourse/components/crm-contact-details";
import CrmContactPanel from "discourse/plugins/discourse-salesforce/discourse/components/crm-contact-panel";
import {
  contactCard,
  contactDetails,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

const CardPreview = <template>
  <div class="crm-card-template-preview__poster">
    {{dBoundAvatarTemplate @contact.avatar_template "small"}}
    <span
      class="crm-card-template-preview__username"
    >{{@contact.username}}</span>
    {{#if @card.badge}}
      <DPill data-test-preview-badge @label={{@card.badge}} @type="info" />
    {{else if @showPlaceholders}}
      <div class="crm-contact-info__placeholder">{{@card.noData.badge}}</div>
    {{/if}}
  </div>
  <CrmContactCard
    @card={{@card}}
    @onViewDetails={{@onViewDetails}}
    @preview={{@showPlaceholders}}
  />
</template>;

export default class CrmCardTemplatePreview extends Component {
  @tracked detailsOpen = false;

  get contact() {
    const { contactId, source } = this.args;
    return (
      source.contacts.find((contact) => contact.id === contactId) ??
      source.contacts[0]
    );
  }

  get hasSections() {
    const { template, source } = this.args;
    return contactDetails(template, source, this.contact).sections.length > 0;
  }

  @action
  toggleDetails() {
    this.detailsOpen = !this.detailsOpen;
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
        {{#let
          (contactCard
            @template @source contact showPlaceholders=@showPlaceholders
          )
          as |card|
        }}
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
          {{#if @onChangeView}}
            <DTabs
              @active={{@view}}
              @label={{i18n "salesforce.card_templates.preview"}}
              @onActivate={{@onChangeView}}
              as |tabs|
            >
              <tabs.Tab
                @key="card"
                @label={{i18n "salesforce.card_templates.preview_card"}}
              >
                <CardPreview
                  @card={{card}}
                  @contact={{contact}}
                  @onViewDetails={{fn @onChangeView "details"}}
                  @showPlaceholders={{@showPlaceholders}}
                />
              </tabs.Tab>
              <tabs.Tab
                @key="details"
                @label={{i18n "salesforce.card_templates.full_details"}}
              >
                <CrmContactDetails
                  class="crm-card-template-preview__details"
                  @contact={{contactDetails
                    @template
                    @source
                    contact
                    showPlaceholders=@showPlaceholders
                  }}
                  @preview={{@showPlaceholders}}
                />
              </tabs.Tab>
            </DTabs>
          {{else}}
            <CardPreview
              @card={{card}}
              @contact={{contact}}
              @onViewDetails={{if this.hasSections this.toggleDetails}}
              @showPlaceholders={{@showPlaceholders}}
            />
          {{/if}}
        {{/let}}
      {{/let}}
    </div>
    {{#if this.detailsOpen}}
      <CrmContactPanel
        @closePanel={{this.toggleDetails}}
        @model={{contactDetails
          @template
          @source
          this.contact
          showPlaceholders=@showPlaceholders
        }}
      />
    {{/if}}
  </template>
}
