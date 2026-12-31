import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { action } from "@ember/object";
import { cancel } from "@ember/runloop";
import { service } from "@ember/service";
import { trustHTML } from "@ember/template";
import Form from "discourse/components/form";
import { popupAjaxError } from "discourse/lib/ajax-error";
import discourseDebounce from "discourse/lib/debounce";
import getURL from "discourse/lib/get-url";
import { escapeExpression } from "discourse/lib/utilities";
import GroupChooser from "discourse/select-kit/components/group-chooser";
import { gt } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dScrollIntoView from "discourse/ui-kit/modifiers/d-scroll-into-view";
import { i18n } from "discourse-i18n";
import CrmCardTemplatePreview from "discourse/plugins/discourse-salesforce/discourse/components/crm-card-template-preview";
import CrmEditorSaveBar from "discourse/plugins/discourse-salesforce/discourse/components/crm-editor-save-bar";
import SyncConfigurationHeading from "discourse/plugins/discourse-salesforce/discourse/components/sync-configuration-heading";
import {
  cardSources,
  cardTemplate,
  loadSource,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";
import {
  conditionNeedsValue,
  conditionsPayload,
  loadSegmentChoices,
  OPERATORS,
  previewSegment,
  propertyLabel,
  propertyOptions,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";

const PREFIX = "salesforce.guided_sync.segments";
const PREVIEW_DELAY = 300;

export default class CrmSegmentEditor extends Component {
  @service a11y;

  @tracked cardContactId;
  @tracked cardSource;
  @tracked foundCardTemplates;
  @tracked foundGroups = [];
  @tracked preview;
  @tracked segment = structuredClone(this.args.record);
  cardJustEnabled = false;
  formData = this.segment;

  #closing = false;
  #form;
  #nextConditionId =
    Math.max(0, ...this.segment.conditions.map((item) => Number(item.id))) + 1;
  #previewRequest = 0;
  #previewTimer;

  constructor() {
    super(...arguments);
    this.#schedulePreview();
    this.#refreshCardPreview();
    window.addEventListener("focus", this.refreshCardTemplates);
  }

  willDestroy() {
    super.willDestroy(...arguments);
    window.removeEventListener("focus", this.refreshCardTemplates);
    this.#previewRequest++;
    cancel(this.#previewTimer);
  }

  get isNew() {
    return !this.args.record?.id;
  }

  get isDirty() {
    return this.#form?.isDirty;
  }

  get title() {
    return this.segment.name || i18n(`${PREFIX}.default_name`);
  }

  get groups() {
    return [
      ...new Map(
        [...this.args.groups, ...this.foundGroups].map((group) => [
          String(group.id),
          group,
        ])
      ).values(),
    ];
  }

  get selectedGroupIds() {
    return this.segment.group_id ? [this.segment.group_id] : [];
  }

  get groupHelpText() {
    const link = `<a href="${getURL("/g/custom/new?source=crm")}" rel="noopener noreferrer" target="_blank" data-test-new-group-link><span>${escapeExpression(i18n("salesforce.guided_sync.new_group"))}</span></a>`;
    return trustHTML(
      i18n("salesforce.guided_sync.new_group_help", { create_link: link })
    );
  }

  get availableCardTemplates() {
    const templates = this.foundCardTemplates ?? this.args.cardTemplates;
    return templates.filter(
      (template) =>
        String(template.configuration_id) ===
        String(this.segment.configuration_id)
    );
  }

  get selectedCardTemplate() {
    return this.availableCardTemplates.find(
      (template) =>
        String(template.id) === String(this.segment.card_template_id)
    );
  }

  get cardPreviewSource() {
    const source = this.cardSource;
    return this.selectedCardTemplate &&
      source?.loaded &&
      String(source.id) === String(this.segment.configuration_id)
      ? source
      : null;
  }

  get cardPreviewTemplate() {
    return cardTemplate(this.selectedCardTemplate);
  }

  get cardTemplateHelpText() {
    const link = `<a href="${getURL("/admin/plugins/discourse-salesforce/card-templates")}" rel="noopener noreferrer" target="_blank" data-test-manage-templates-link><span>${escapeExpression(i18n(`${PREFIX}.manage_templates`))}</span></a>`;
    return trustHTML(
      i18n(`${PREFIX}.manage_templates_help`, { manage_link: link })
    );
  }

  get missingProperty() {
    const properties = this.properties;
    const missing = this.segment.conditions
      .map((item) => item.property)
      .filter(
        (propertyId) =>
          propertyId && !properties.some((item) => item.id === propertyId)
      );
    return missing[0] && propertyLabel(missing[0], properties);
  }

  get operators() {
    return OPERATORS.map((operator) => ({
      ...operator,
      label: i18n(`${PREFIX}.operators.${operator.id}`),
    }));
  }

  get previewSummary() {
    if (!this.preview) {
      return null;
    }
    let summary;
    if (this.preview.total === 0) {
      summary = i18n(`${PREFIX}.preview_no_crm_data`);
    } else if (this.preview.count === 0) {
      summary = i18n(`${PREFIX}.preview_no_matches`);
    } else {
      summary = i18n(`${PREFIX}.preview`, {
        count: this.preview.total,
        matched: this.preview.count,
      });
    }
    return { summary };
  }

  get properties() {
    return propertyOptions(this.args.properties, this.segment.configuration_id);
  }

  get submitLabel() {
    return this.isNew
      ? `${PREFIX}.create`
      : "salesforce.guided_sync.save_changes";
  }

  @action
  addCondition() {
    this.#setConditions([
      ...this.segment.conditions,
      {
        id: this.#nextConditionId++,
        property: "",
        operator: "equals",
        value: "",
      },
    ]);
  }

  @action
  confirmLeave() {
    return !this.#closing;
  }

  @action
  close() {
    this.#closing = true;
    return this.args.onClose?.();
  }

  @action
  applyName(value) {
    this.#form?.set("name", value);
    this.segment = { ...this.segment, name: value };
  }

  @action
  compareGroups(a, b) {
    return String(a.id) === String(b.id);
  }

  @action
  changeCardContact(contactId) {
    this.cardContactId = contactId;
  }

  @action
  async refreshCardTemplates() {
    if (!this.segment.show_card) {
      return;
    }
    const result = await loadSegmentChoices().catch(() => null);
    if (result) {
      this.foundCardTemplates = result.card_templates;
      this.#refreshCardPreview();
    }
  }

  @action
  async refreshGroups() {
    try {
      const result = await loadSegmentChoices();
      this.foundGroups = result.groups;
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  selectGroup(ids) {
    const groupId = ids[0] ?? null;
    if (String(groupId) === String(this.segment.group_id)) {
      return;
    }
    this.#form.set("group_id", groupId);
    this.#form.set("remove_unmatched", false);
    this.segment = {
      ...this.segment,
      group_id: groupId,
      remove_unmatched: false,
    };
  }

  @action
  needsValue(operatorId) {
    return conditionNeedsValue(operatorId);
  }

  @action
  registerForm(form) {
    this.#form = form;
  }

  @action
  removeCondition(index) {
    this.#setConditions(
      this.segment.conditions.filter((item, itemIndex) => itemIndex !== index)
    );
  }

  @action
  submitForm() {
    return this.#form.submit();
  }

  @action
  async save() {
    if (!this.args.onSave) {
      return;
    }
    if (await this.args.onSave(this.segment)) {
      this.#form.commit();
      this.a11y.announce(i18n(`${PREFIX}.saved`));
      await this.close();
    }
  }

  @action
  setCondition(property, value, { index }) {
    this.#setConditions(
      this.segment.conditions.map((item, itemIndex) =>
        itemIndex === index ? { ...item, [property]: value } : item
      )
    );
  }

  @action
  setConfiguration(value, { set }) {
    set("configuration_id", value);
    set("card_template_id", null);
    this.segment = {
      ...this.segment,
      configuration_id: value,
      card_template_id: null,
    };
    this.#setConditions([
      {
        id: this.#nextConditionId++,
        property: "",
        operator: "equals",
        value: "",
      },
    ]);
  }

  @action
  setField(value, { name, set }) {
    set(name, value);
    this.segment = { ...this.segment, [name]: value };
    if (name === "match") {
      this.#schedulePreview();
    }
    if (name === "show_card") {
      this.cardJustEnabled = value;
    }
    if (name === "show_card" || name === "card_template_id") {
      this.#refreshCardPreview();
    }
  }

  @action
  validateSegment(data, { addError, removeError }) {
    removeError("card_template_id");
    removeError("conditions");
    removeError("group_id");
    const complete = data.conditions.filter(
      (item) => item.property && item.operator
    );
    const blank = data.conditions.some(
      (item) => this.needsValue(item.operator) && !item.value?.trim()
    );
    if (complete.length === 0 || blank) {
      addError("conditions", {
        title: i18n(`${PREFIX}.conditions_title`),
        message: i18n(`${PREFIX}.errors.incomplete_conditions`),
      });
    }
    if (data.sync_group && !data.group_id) {
      addError("group_id", {
        title: i18n(`${PREFIX}.group`),
        message: i18n(`${PREFIX}.errors.group_required`),
      });
    }
    if (data.show_card && !this.selectedCardTemplate) {
      addError("card_template_id", {
        title: i18n(`${PREFIX}.card_template`),
        message: i18n(`${PREFIX}.errors.card_template_required`),
      });
    }
  }

  async #refreshCardPreview() {
    if (
      !this.segment.show_card ||
      !this.selectedCardTemplate ||
      this.cardPreviewSource
    ) {
      return;
    }
    const [source] = cardSources(
      this.args.configurations.filter(
        (item) => String(item.id) === String(this.segment.configuration_id)
      ),
      this.args.properties
    );
    const loaded = await loadSource(source);
    if (String(loaded.id) === String(this.segment.configuration_id)) {
      this.cardSource = loaded;
    }
  }

  #setConditions(conditions) {
    this.#form?.set("conditions", conditions);
    this.segment = { ...this.segment, conditions };
    this.#schedulePreview();
  }

  #schedulePreview() {
    this.#previewRequest++;
    this.#previewTimer = discourseDebounce(
      this,
      this.#loadPreview,
      PREVIEW_DELAY
    );
  }

  async #loadPreview() {
    const conditions = conditionsPayload(this.segment);
    const complete = conditions[this.segment.match].filter(
      (item) => !this.needsValue(item.operator) || item.value.trim()
    );
    if (complete.length === 0 || this.missingProperty) {
      this.preview = null;
      return;
    }
    const request = this.#previewRequest;
    try {
      const result = await previewSegment(this.segment.configuration_id, {
        [this.segment.match]: complete,
      });
      if (request === this.#previewRequest) {
        this.preview = result;
      }
    } catch {
      if (request === this.#previewRequest) {
        this.preview = null;
      }
    }
  }

  <template>
    <div class="crm-segment-editor admin-config-page__main-area" ...attributes>
      <SyncConfigurationHeading
        class="crm-segment-editor__heading"
        @editable={{if @record.id @onSave}}
        @onApply={{this.applyName}}
        @title={{this.title}}
      />

      <Form
        class="crm-segment-form"
        @data={{this.formData}}
        @commitOnSubmit={{false}}
        @onDirtyCheck={{this.confirmLeave}}
        @onRegisterApi={{this.registerForm}}
        @onSubmit={{this.save}}
        @validate={{this.validateSegment}}
        @validateOn="submit"
        as |form|
      >
        {{#if this.isNew}}
          <form.Field
            @format="large"
            @name="name"
            @onSet={{this.setField}}
            @title={{i18n "salesforce.guided_sync.segments.name"}}
            @type="input"
            @validation="required:trim"
            as |field|
          >
            <field.Control @maxlength={{60}} />
          </form.Field>
        {{/if}}
        <form.Section
          @subtitle={{i18n
            "salesforce.guided_sync.segments.conditions_description"
          }}
          @title={{i18n "salesforce.guided_sync.segments.conditions_title"}}
        >
          {{#if (gt @configurations.length 1)}}
            <form.Field
              @disabled={{@record.id}}
              @format="large"
              @name="configuration_id"
              @onSet={{this.setConfiguration}}
              @title={{i18n "salesforce.guided_sync.segments.pull"}}
              @type="select"
              @validation="required"
              as |field|
            >
              <field.Control as |select|>
                {{#each @configurations key="id" as |configuration|}}
                  <select.Option
                    @value={{configuration.id}}
                  >{{configuration.name}}</select.Option>
                {{/each}}
              </field.Control>
            </form.Field>
          {{/if}}
          {{#if this.missingProperty}}
            <form.Alert @type="warning">{{i18n
                "salesforce.guided_sync.segments.errors.property_not_pulled"
                property=this.missingProperty
              }}</form.Alert>
          {{/if}}
          <form.Container
            id="control-conditions"
            @direction="column"
            @format="full"
            @title={{i18n "salesforce.guided_sync.segments.conditions"}}
          >
            <form.Collection @name="conditions" as |collection index item|>
              <form.Row data-test-condition={{item.id}} as |row|>
                <row.Col @size={{4}}>
                  <collection.Field
                    @name="property"
                    @onSet={{fn this.setCondition "property"}}
                    @showTitle={{false}}
                    @title={{i18n "salesforce.guided_sync.segments.property"}}
                    @type="select"
                    @validation="required"
                    as |field|
                  >
                    <field.Control
                      @nonePlaceholder={{i18n
                        "salesforce.guided_sync.segments.choose_property"
                      }}
                      as |select|
                    >
                      {{#each this.properties key="id" as |property|}}
                        <select.Option
                          @value={{property.id}}
                        >{{property.label}}</select.Option>
                      {{/each}}
                    </field.Control>
                  </collection.Field>
                </row.Col>
                <row.Col @size={{3}}>
                  <collection.Field
                    @name="operator"
                    @onSet={{fn this.setCondition "operator"}}
                    @showTitle={{false}}
                    @title={{i18n "salesforce.guided_sync.segments.operator"}}
                    @type="select"
                    @validation="required"
                    as |field|
                  >
                    <field.Control as |select|>
                      {{#each this.operators key="id" as |operator|}}
                        <select.Option
                          @value={{operator.id}}
                        >{{operator.label}}</select.Option>
                      {{/each}}
                    </field.Control>
                  </collection.Field>
                </row.Col>
                {{#if (this.needsValue item.operator)}}
                  <row.Col @size={{4}}>
                    <collection.Field
                      @name="value"
                      @onSet={{fn this.setCondition "value"}}
                      @showTitle={{false}}
                      @title={{i18n "salesforce.guided_sync.segments.value"}}
                      @type="input"
                      as |field|
                    >
                      <field.Control
                        aria-label={{i18n
                          "salesforce.guided_sync.segments.value"
                        }}
                        placeholder={{i18n
                          "salesforce.guided_sync.segments.value"
                        }}
                      />
                    </collection.Field>
                  </row.Col>
                {{/if}}
                <row.Col @size={{1}}>
                  <form.Button
                    class="btn-transparent crm-segment-editor__remove-condition"
                    data-test-remove-condition={{item.id}}
                    @action={{fn this.removeCondition index}}
                    @icon="trash-can"
                    @label="delete"
                    @title="salesforce.guided_sync.segments.remove_condition"
                  />
                </row.Col>
              </form.Row>
            </form.Collection>
            <DButton
              class="btn-flat"
              data-test-add-condition
              @action={{this.addCondition}}
              @icon="plus"
              @label="salesforce.guided_sync.segments.add_condition"
            />
          </form.Container>
          <form.Field
            @name="match"
            @onSet={{this.setField}}
            @title={{i18n "salesforce.guided_sync.segments.match"}}
            @type="radio-group"
            @validation="required"
            as |field|
          >
            <field.Control class="--inline" as |radioGroup|>
              <radioGroup.Radio @value="all">{{i18n
                  "salesforce.guided_sync.segments.match_all"
                }}</radioGroup.Radio>
              <radioGroup.Radio @value="any">{{i18n
                  "salesforce.guided_sync.segments.match_any"
                }}</radioGroup.Radio>
            </field.Control>
          </form.Field>
          <div class="crm-segment-editor__preview" data-test-preview>
            {{#if this.previewSummary}}
              <div
                class="crm-segment-editor__preview-summary"
              >{{this.previewSummary.summary}}</div>
            {{else}}
              <div class="crm-segment-editor__preview-placeholder">{{i18n
                  "salesforce.guided_sync.segments.preview_empty"
                }}</div>
            {{/if}}
          </div>
        </form.Section>

        <form.Section
          @title={{i18n "salesforce.guided_sync.segments.outcomes_title"}}
        >
          <form.Field
            @name="sync_group"
            @onSet={{this.setField}}
            @title={{i18n "salesforce.guided_sync.segments.sync_group"}}
            @type="checkbox"
            as |field|
          >
            <field.Control />
          </form.Field>
          {{#if this.segment.sync_group}}
            <form.Field
              @format="large"
              @description={{i18n "salesforce.guided_sync.segments.group_help"}}
              @helpText={{this.groupHelpText}}
              @name="group_id"
              @showOptional={{false}}
              @title={{i18n "salesforce.guided_sync.segments.group"}}
              @type="custom"
              as |field|
            >
              <field.Control>
                <GroupChooser
                  @content={{this.groups}}
                  @onChange={{this.selectGroup}}
                  @onOpen={{this.refreshGroups}}
                  @options={{hash
                    caretDownIcon="angle-down"
                    caretUpIcon="angle-up"
                    maximum=1
                    none="salesforce.guided_sync.segments.choose_group"
                  }}
                  @value={{this.selectedGroupIds}}
                />
              </field.Control>
            </form.Field>
            {{#if this.segment.group_id}}
              <form.Field
                @name="remove_unmatched"
                @onSet={{this.setField}}
                @title={{i18n
                  "salesforce.guided_sync.segments.remove_unmatched"
                }}
                @type="checkbox"
                as |field|
              >
                <field.Control />
              </form.Field>
            {{/if}}
          {{/if}}
          <form.Field
            @name="show_card"
            @onSet={{this.setField}}
            @title={{i18n "salesforce.guided_sync.segments.show_card"}}
            @type="checkbox"
            as |field|
          >
            <field.Control />
          </form.Field>
          {{#if this.segment.show_card}}
            <form.Field
              class="crm-segment-editor__card-template"
              @description={{i18n
                "salesforce.guided_sync.segments.card_template_help"
              }}
              @format="large"
              @helpText={{this.cardTemplateHelpText}}
              @name="card_template_id"
              @onSet={{this.setField}}
              @showOptional={{false}}
              @title={{i18n "salesforce.guided_sync.segments.card_template"}}
              @type="select"
              {{dScrollIntoView this.cardJustEnabled}}
              as |field|
            >
              <field.Control
                @includeNone={{true}}
                @nonePlaceholder={{i18n
                  "salesforce.guided_sync.segments.choose_card_template"
                }}
                as |select|
              >
                {{#each this.availableCardTemplates key="id" as |template|}}
                  <select.Option
                    @value={{template.id}}
                  >{{template.name}}</select.Option>
                {{/each}}
              </field.Control>
            </form.Field>
            {{#if this.cardPreviewSource}}
              <CrmCardTemplatePreview
                class="--segment"
                @contactId={{this.cardContactId}}
                @onChangeContact={{this.changeCardContact}}
                @source={{this.cardPreviewSource}}
                @template={{this.cardPreviewTemplate}}
              >
                <h3>{{i18n "salesforce.card_templates.preview"}}</h3>
              </CrmCardTemplatePreview>
            {{/if}}
          {{/if}}
        </form.Section>

        <CrmEditorSaveBar
          @submitButton={{form.Submit}}
          @title={{this.title}}
          @submitLabel={{this.submitLabel}}
          @isDirty={{this.isDirty}}
          @isNew={{this.isNew}}
          @onSubmit={{this.submitForm}}
          @onDiscard={{if @onClose this.close}}
        />
      </Form>
    </div>
  </template>
}
