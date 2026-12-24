import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { concat, fn, hash } from "@ember/helper";
import { action } from "@ember/object";
import { trackedMap } from "@ember/reactive/collections";
import { service } from "@ember/service";
import BackButton from "discourse/components/back-button";
import Form from "discourse/components/form";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { gte, not } from "discourse/truth-helpers";
import DConditionalLoadingSpinner from "discourse/ui-kit/d-conditional-loading-spinner";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DPill from "discourse/ui-kit/d-pill";
import DReorderableList from "discourse/ui-kit/d-reorderable-list";
import dBoundAvatarTemplate from "discourse/ui-kit/helpers/d-bound-avatar-template";
import DSelect from "discourse/ui-kit/select/d-select";
import { i18n } from "discourse-i18n";
import CrmContactCard from "discourse/plugins/discourse-salesforce/discourse/components/crm-contact-card";
import {
  badgeProperties,
  contactCard,
  emptyContent,
  loadSource,
  MAX_DETAILS,
  MAX_TAGS,
  saveCardTemplate,
  TEMPLATES_ROUTE,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

export default class CrmCardTemplateEditor extends Component {
  @service router;
  @service toasts;

  @tracked contactId;
  @tracked form;

  loadedSources = trackedMap();

  get draft() {
    return Object.fromEntries(
      Object.keys(this.args.template).map((key) => [key, this.form.get(key)])
    );
  }

  get title() {
    return i18n(
      this.args.template.id
        ? "salesforce.card_templates.edit"
        : "salesforce.card_templates.new"
    );
  }

  @action
  addDetail() {
    this.form.set("details", [...this.form.get("details"), { property: null }]);
  }

  @action
  changeContact(contactId) {
    this.contactId = contactId;
  }

  @action
  async changeSource(sourceId, { set }) {
    await this.form.setProperties(emptyContent());
    await set("source_id", sourceId);

    const source = this.sourceFor(sourceId);
    if (!source.loaded) {
      this.loadedSources.set(sourceId, { ...source, error: null });
      this.loadedSources.set(sourceId, await loadSource(source));
    }
  }

  @action
  contactFor(source) {
    return (
      source.contacts.find((contact) => contact.id === this.contactId) ??
      source.contacts[0]
    );
  }

  @action
  detailLabel(source, detail) {
    return (
      source.properties.find(({ id }) => id === detail.property)?.label ??
      i18n("salesforce.card_templates.new_detail")
    );
  }

  @action
  hasContent({ heading, subheading, highlight, tags, details }) {
    return Boolean(
      heading || subheading || highlight || tags.length || details.length
    );
  }

  @action
  moveDetail({ proposedToItems }) {
    this.#clearDetailErrors();
    this.form.set("details", [...proposedToItems]);
  }

  position(index) {
    return index + 1;
  }

  @action
  registerForm(api) {
    this.form = api;
  }

  @action
  removeDetail(_detail, index) {
    this.#clearDetailErrors();
    this.form.set(
      "details",
      this.form.get("details").filter((_, position) => position !== index)
    );
  }

  @action
  async save(data) {
    try {
      await saveCardTemplate(this.args.template.id, data);
      this.toasts.success({
        duration: "short",
        data: { message: i18n("salesforce.card_templates.saved") },
      });
      this.router.transitionTo(TEMPLATES_ROUTE);
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  sourceFor(sourceId) {
    return (
      this.loadedSources.get(sourceId) ??
      this.args.sources.find((source) => source.id === sourceId)
    );
  }

  #clearDetailErrors() {
    this.form
      .get("details")
      .forEach((_, index) =>
        this.form.removeError(`details.${index}.property`)
      );
  }

  <template>
    <BackButton
      @label="salesforce.card_templates.back"
      @route={{TEMPLATES_ROUTE}}
    />
    <DPageSubheader @titleHeadingLevel={{1}} @titleLabel={{this.title}} />

    <div class="crm-card-template-editor" ...attributes>
      <Form
        @data={{@template}}
        @onRegisterApi={{this.registerForm}}
        @onSubmit={{this.save}}
        as |form data|
      >
        {{#let (this.sourceFor data.source_id) as |source|}}
          <form.Section @title={{i18n "salesforce.card_templates.general"}}>
            <form.Field
              @format="large"
              @name="name"
              @title={{i18n "salesforce.card_templates.name"}}
              @type="input"
              @validation="required"
              as |field|
            >
              <field.Control />
            </form.Field>

            <form.Field
              @format="large"
              @name="source_id"
              @onSet={{this.changeSource}}
              @title={{i18n "salesforce.card_templates.data_source"}}
              @type="select"
              @validation="required"
              as |field|
            >
              <field.Control @options={{@sources}} @variant="static" />
            </form.Field>

            <form.Field
              @format="full"
              @name="group_ids"
              @title={{i18n "salesforce.card_templates.visible_to"}}
              @type="select"
              @validation="required"
              as |field|
            >
              <field.Control @multiple={{true}} @options={{@groups}} />
            </form.Field>
          </form.Section>

          <form.Section
            @title={{i18n "salesforce.card_templates.card_content"}}
          >
            {{#if source.error}}
              <form.Alert @type="error">{{source.error}}</form.Alert>
            {{else if source.loaded}}
              <form.Field
                @description={{i18n
                  "salesforce.card_templates.badge_description"
                }}
                @name="badge"
                @title={{i18n "salesforce.card_templates.badge"}}
                @type="select"
                @validation="required"
                as |field|
              >
                <field.Control
                  @labelField="label"
                  @options={{badgeProperties source}}
                />
              </form.Field>

              <form.Row as |row|>
                <row.Col @size={{6}}>
                  <form.Field
                    @format="full"
                    @name="heading"
                    @title={{i18n "salesforce.card_templates.heading"}}
                    @type="select"
                    @validation="required"
                    as |field|
                  >
                    <field.Control
                      @labelField="label"
                      @options={{source.properties}}
                    />
                  </form.Field>
                </row.Col>
                <row.Col @size={{6}}>
                  <form.Field
                    @format="full"
                    @name="subheading"
                    @showOptional={{false}}
                    @title={{i18n "salesforce.card_templates.subheading"}}
                    @type="select"
                    as |field|
                  >
                    <field.Control
                      @labelField="label"
                      @options={{source.properties}}
                    />
                  </form.Field>
                </row.Col>
              </form.Row>

              <form.Field
                @name="highlight"
                @showOptional={{false}}
                @title={{i18n "salesforce.card_templates.highlight"}}
                @type="select"
                as |field|
              >
                <field.Control
                  @labelField="label"
                  @options={{source.properties}}
                />
              </form.Field>

              {{! TODO: use FormKit's select once it supports @maximum }}
              <form.Field
                @description={{i18n
                  "salesforce.card_templates.tags_description"
                }}
                @format="full"
                @name="tags"
                @showOptional={{false}}
                @title={{i18n "salesforce.card_templates.tags"}}
                @type="custom"
                as |field|
              >
                <field.Control>
                  <DSelect
                    @ariaLabelledBy={{field.labelId}}
                    @caretIcon="plus"
                    @describedBy={{field.describedBy}}
                    @id={{field.id}}
                    @labelField="label"
                    @maximum={{MAX_TAGS}}
                    @multiple={{true}}
                    @onChange={{field.set}}
                    @options={{source.properties}}
                    @value={{field.value}}
                  />
                </field.Control>
              </form.Field>

              <form.Container
                @direction="column"
                @format="full"
                @subtitle={{i18n
                  "salesforce.card_templates.details_description"
                }}
                @title={{i18n "salesforce.card_templates.details"}}
              >
                <DReorderableList
                  class="crm-card-template-editor__details"
                  @items={{data.details}}
                  @key="@index"
                  @label={{fn this.detailLabel source}}
                  @onMove={{this.moveDetail}}
                  @onRemove={{this.removeDetail}}
                >
                  <:row as |_item row|>
                    <form.Object
                      @name={{concat "details." row.index}}
                      as |detail|
                    >
                      <detail.Field
                        @format="full"
                        @name="property"
                        @showTitle={{false}}
                        @title={{i18n
                          "salesforce.card_templates.detail_property"
                          number=(this.position row.index)
                        }}
                        @type="select"
                        @validation="required"
                        as |field|
                      >
                        <field.Control
                          @labelField="label"
                          @options={{source.properties}}
                        />
                      </detail.Field>
                    </form.Object>
                  </:row>
                </DReorderableList>
                <form.Button
                  class="btn-default btn-small"
                  data-test-add-detail
                  @action={{this.addDetail}}
                  @disabled={{gte data.details.length MAX_DETAILS}}
                  @label="salesforce.card_templates.add_detail"
                />
              </form.Container>
            {{else}}
              <DConditionalLoadingSpinner @condition={{true}} />
            {{/if}}
          </form.Section>

          <form.Actions>
            <form.Submit
              @disabled={{not source.loaded}}
              @label="salesforce.card_templates.save"
            />
            <form.Button
              @display="link"
              @label="cancel"
              @route={{TEMPLATES_ROUTE}}
            />
          </form.Actions>
        {{/let}}
      </Form>
      {{#let this.draft as |data|}}
        {{#let (this.sourceFor data.source_id) as |source|}}
          <div class="crm-card-template-editor__preview">
            <h2>{{i18n "salesforce.card_templates.preview"}}</h2>
            <div>{{i18n "salesforce.card_templates.preview_description"}}</div>
            {{#let (this.contactFor source) as |contact|}}
              {{#let (contactCard data source contact) as |card|}}
                <DSelect
                  @clearMode="never"
                  @onChange={{this.changeContact}}
                  @options={{source.contacts}}
                  @texts={{hash
                    ariaLabel=(i18n "salesforce.card_templates.preview_contact")
                  }}
                  @value={{contact.id}}
                />
                <div class="crm-card-template-editor__poster">
                  {{dBoundAvatarTemplate contact.avatar_template "small"}}
                  <span
                    class="crm-card-template-editor__username"
                  >{{contact.username}}</span>
                  {{#if card.badge}}
                    <DPill
                      data-test-preview-badge
                      @label={{card.badge}}
                      @type="info"
                    />
                  {{/if}}
                </div>
                {{#if (this.hasContent card)}}
                  <CrmContactCard @card={{card}} @preview={{true}} />
                {{else}}
                  <span>{{i18n
                      "salesforce.card_templates.preview_empty"
                    }}</span>
                {{/if}}
              {{/let}}
            {{/let}}
          </div>
        {{/let}}
      {{/let}}
    </div>
  </template>
}
