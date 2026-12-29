import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { concat, fn } from "@ember/helper";
import { action } from "@ember/object";
import { trackedMap } from "@ember/reactive/collections";
import { service } from "@ember/service";
import BackButton from "discourse/components/back-button";
import Form from "discourse/components/form";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { eq, gt, gte, lt, not } from "discourse/truth-helpers";
import DConditionalLoadingSpinner from "discourse/ui-kit/d-conditional-loading-spinner";
import DModal from "discourse/ui-kit/d-modal";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DReorderableList from "discourse/ui-kit/d-reorderable-list";
import dConcatClass from "discourse/ui-kit/helpers/d-concat-class";
import DSelect from "discourse/ui-kit/select/d-select";
import { i18n } from "discourse-i18n";
import CrmCardTemplatePreview from "discourse/plugins/discourse-salesforce/discourse/components/crm-card-template-preview";
import CrmCardTemplateSection from "discourse/plugins/discourse-salesforce/discourse/components/crm-card-template-section";
import {
  badgeProperties,
  emptyContent,
  highlightProperties,
  loadSource,
  MAX_DETAILS,
  MAX_TAGS,
  missingProperty,
  saveCardTemplate,
  TEMPLATES_ROUTE,
  withStored,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";
import { propertyLabel } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";

const INDEX_KEY = "@index";

export default class CrmCardTemplateEditor extends Component {
  @service capabilities;
  @service router;
  @service toasts;

  @tracked contactId;
  @tracked form;
  @tracked previewOpen = false;
  @tracked previewView = "card";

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
  addSection() {
    this.form.set("sections", [
      ...this.form.get("sections"),
      { title: "", fields: [{ property: null }] },
    ]);
  }

  @action
  changeContact(contactId) {
    this.contactId = contactId;
  }

  @action
  changePreviewView(view) {
    this.previewView = view;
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
  detailLabel(source, detail) {
    return detail.property
      ? propertyLabel(detail.property, source.properties)
      : i18n("salesforce.card_templates.new_detail");
  }

  @action
  changeSectionFields(index, fields) {
    if (fields.length <= this.form.get(`sections.${index}.fields`).length) {
      this.#clearSectionFieldErrors(index);
    }
    this.form.set(`sections.${index}.fields`, fields);
  }

  @action
  moveSection(index, offset) {
    const sections = [...this.form.get("sections")];
    const [section] = sections.splice(index, 1);
    sections.splice(index + offset, 0, section);

    this.#clearSectionErrors();
    this.form.set("sections", sections);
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
  removeSection(index) {
    this.#clearSectionErrors();
    this.form.set(
      "sections",
      this.form.get("sections").filter((_, position) => position !== index)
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

  #clearSectionErrors() {
    this.form
      .get("sections")
      .forEach((_, index) => this.#clearSectionFieldErrors(index));
  }

  #clearSectionFieldErrors(index) {
    this.form
      .get(`sections.${index}.fields`)
      .forEach((_, position) =>
        this.form.removeError(`sections.${index}.fields.${position}.property`)
      );
  }

  @action
  togglePreview() {
    this.previewOpen = !this.previewOpen;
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
              @title={{i18n "salesforce.card_templates.template_name"}}
              @type="input"
              @validation="required"
              as |field|
            >
              <field.Control />
            </form.Field>

            <form.Field
              @disabled={{if @template.id true}}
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
              {{#let (missingProperty data source) as |missing|}}
                {{#if missing}}
                  <form.Alert @type="warning">{{i18n
                      "salesforce.card_templates.property_not_pulled"
                      property=missing
                    }}</form.Alert>
                {{/if}}
              {{/let}}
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
                  @options={{withStored
                    (badgeProperties source)
                    source
                    data.badge
                  }}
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
                      @options={{withStored
                        source.properties
                        source
                        data.heading
                      }}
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
                      @options={{withStored
                        source.properties
                        source
                        data.subheading
                      }}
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
                  @options={{withStored
                    (highlightProperties source)
                    source
                    data.highlight
                  }}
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
                    @options={{withStored source.properties source data.tags}}
                    @value={{field.value}}
                  />
                </field.Control>
              </form.Field>

              <form.Container
                @direction="column"
                @format="full"
                @subtitle={{i18n
                  "salesforce.card_templates.details_description"
                  maximum=MAX_DETAILS
                }}
                @title={{i18n "salesforce.card_templates.details"}}
              >
                <DReorderableList
                  class="crm-card-template-editor__details"
                  @items={{data.details}}
                  @key={{INDEX_KEY}}
                  @label={{fn this.detailLabel source}}
                  @onMove={{this.moveDetail}}
                  @onRemove={{this.removeDetail}}
                >
                  <:row as |item row|>
                    <form.Object
                      @name={{concat "details." row.index}}
                      as |detail|
                    >
                      <detail.Field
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
                          @options={{withStored
                            source.properties
                            source
                            item.property
                          }}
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

          {{#if source.loaded}}
            {{! TODO: replace the section component and its move, remove and error handling with FormKit's reorderable collection once it's available }}
            <form.Section
              @subtitle={{i18n
                "salesforce.card_templates.full_details_description"
              }}
              @title={{i18n "salesforce.card_templates.full_details"}}
            >
              <form.Collection
                class="crm-card-template-editor__sections --full"
                @name="sections"
                @tagName="ol"
                as |collection index item|
              >
                <CrmCardTemplateSection
                  @collection={{collection}}
                  @form={{form}}
                  @onChangeFields={{fn this.changeSectionFields index}}
                  @onMoveDown={{if
                    (lt (this.position index) data.sections.length)
                    (fn this.moveSection index 1)
                  }}
                  @onMoveUp={{if (gt index 0) (fn this.moveSection index -1)}}
                  @onRemove={{fn this.removeSection index}}
                  @section={{item}}
                  @source={{source}}
                />
              </form.Collection>
              <form.Actions>
                <form.Button
                  class="btn-default btn-small"
                  @action={{this.addSection}}
                  @label="salesforce.card_templates.add_section"
                />
              </form.Actions>
            </form.Section>
          {{/if}}

          <form.Actions>
            <form.Submit
              @disabled={{not source.loaded}}
              @label="salesforce.card_templates.save"
            />
            {{#unless this.capabilities.viewport.lg}}
              <form.Button
                class="btn-default"
                data-test-open-preview
                @action={{this.togglePreview}}
                @label="salesforce.card_templates.preview"
              />
            {{/unless}}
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
          {{#if this.capabilities.viewport.lg}}
            <CrmCardTemplatePreview
              class={{dConcatClass
                "--editor"
                (if (eq this.previewView "details") "--details")
              }}
              @contactId={{this.contactId}}
              @onChangeContact={{this.changeContact}}
              @onChangeView={{this.changePreviewView}}
              @showPlaceholders={{true}}
              @source={{source}}
              @template={{data}}
              @view={{this.previewView}}
            >
              <h3>{{i18n "salesforce.card_templates.preview"}}</h3>
            </CrmCardTemplatePreview>
          {{else if this.previewOpen}}
            <DModal
              @closeModal={{this.togglePreview}}
              @title={{i18n "salesforce.card_templates.preview"}}
            >
              <:body>
                <CrmCardTemplatePreview
                  @contactId={{this.contactId}}
                  @onChangeContact={{this.changeContact}}
                  @onChangeView={{this.changePreviewView}}
                  @showPlaceholders={{true}}
                  @source={{source}}
                  @template={{data}}
                  @view={{this.previewView}}
                />
              </:body>
            </DModal>
          {{/if}}
        {{/let}}
      {{/let}}
    </div>
  </template>
}
