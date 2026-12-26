import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { action } from "@ember/object";
import { cancel } from "@ember/runloop";
import { service } from "@ember/service";
import { trustHTML } from "@ember/template";
import Form from "discourse/components/form";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import discourseDebounce from "discourse/lib/debounce";
import getURL from "discourse/lib/get-url";
import { escapeExpression } from "discourse/lib/utilities";
import GroupChooser from "discourse/select-kit/components/group-chooser";
import { gt } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DMultiSelect from "discourse/ui-kit/d-multi-select";
import { i18n } from "discourse-i18n";
import CrmEditorSaveBar from "discourse/plugins/discourse-salesforce/discourse/components/crm-editor-save-bar";
import CrmFlair from "discourse/plugins/discourse-salesforce/discourse/components/crm-flair";
import SyncConfigurationHeading from "discourse/plugins/discourse-salesforce/discourse/components/sync-configuration-heading";
import {
  conditionNeedsValue,
  conditionsPayload,
  configurationProperties,
  flairGroups,
  OPERATORS,
  previewSegment,
  propertyLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import { providerIcon } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const PREFIX = "salesforce.guided_sync.segments";
const PREVIEW_DELAY = 300;

export default class CrmSegmentEditor extends Component {
  @service a11y;

  @tracked foundGroups = [];
  @tracked preview;
  @tracked segment = structuredClone(this.args.record);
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
  }

  willDestroy() {
    super.willDestroy(...arguments);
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

  get syncGroups() {
    return this.groups.filter((group) => !group.automatic);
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

  get selectedFlairGroups() {
    return flairGroups(this.segment.flair_group_ids, this.groups);
  }

  get selectedFlairProperties() {
    return this.segment.flair_properties
      .map((id) => this.properties.find((item) => item.id === id))
      .filter(Boolean);
  }

  get flairPreview() {
    const provider = this.args.configurations.find(
      (item) => String(item.id) === String(this.segment.configuration_id)
    )?.provider;
    const textProperty = this.properties.find(
      (item) => item.id === this.segment.flair_text_property
    );
    return {
      provider,
      icon: providerIcon(provider),
      text: textProperty?.shortLabel || this.title,
      properties: this.selectedFlairProperties.map((property) => ({
        label: property.shortLabel,
        value: i18n(`${PREFIX}.flair_preview_value`),
      })),
    };
  }

  get configurationProperties() {
    return configurationProperties(
      this.args.properties,
      this.segment.configuration_id
    );
  }

  get missingProperty() {
    const properties = this.configurationProperties;
    const missing = this.segment.conditions
      .map((item) => item.property)
      .filter(
        (propertyId) =>
          propertyId && !properties.some((item) => item.id === propertyId)
      );
    return missing[0] && propertyLabel(missing[0], properties);
  }

  get missingFlairProperty() {
    const properties = this.configurationProperties;
    const missing = [
      this.segment.flair_text_property,
      ...this.segment.flair_properties,
    ].find(
      (propertyId) =>
        propertyId && !properties.some((item) => item.id === propertyId)
    );
    return missing && propertyLabel(missing, properties);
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
    return this.configurationProperties.map((property) => ({
      ...property,
      shortLabel: property.label,
      label: i18n(`${PREFIX}.property_option`, {
        object: i18n(`${PREFIX}.objects.${property.object}`, {
          defaultValue: property.object,
        }),
        label: property.label,
      }),
    }));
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
  async refreshGroups() {
    try {
      const result = await ajax("/salesforce/admin/guided-sync/segments.json");
      this.foundGroups = result.groups;
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  async findFlairGroups(query) {
    const term = (query || "").toLowerCase();
    return this.groups.filter((group) =>
      group.name.toLowerCase().includes(term)
    );
  }

  @action
  async findFlairProperties(query) {
    const term = (query || "").toLowerCase();
    return this.properties.filter(
      (property) =>
        property.label.toLowerCase().includes(term) ||
        property.name.toLowerCase().includes(term)
    );
  }

  @action
  compareProperties(a, b) {
    return a.id === b.id;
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
  selectFlairGroups(groups) {
    const ids = groups.map((group) => group.id);
    this.#form?.set("flair_group_ids", ids);
    this.segment = { ...this.segment, flair_group_ids: ids };
  }

  @action
  selectFlairProperties(properties) {
    const ids = properties.map((property) => property.id);
    this.#form?.set("flair_properties", ids);
    this.segment = { ...this.segment, flair_properties: ids };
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
    this.segment = { ...this.segment, configuration_id: value };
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
  }

  @action
  validateSegment(data, { addError, removeError }) {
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
              @title={{i18n "salesforce.guided_sync.segments.configuration"}}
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
                  @content={{this.syncGroups}}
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
            @name="flair_enabled"
            @onSet={{this.setField}}
            @title={{i18n "salesforce.guided_sync.segments.show_flair"}}
            @type="checkbox"
            as |field|
          >
            <field.Control />
          </form.Field>
          {{#if this.segment.flair_enabled}}
            {{#if this.missingFlairProperty}}
              <form.Alert @type="warning">{{i18n
                  "salesforce.guided_sync.segments.errors.flair_property_not_pulled"
                  property=this.missingFlairProperty
                }}</form.Alert>
            {{/if}}
            <form.Field
              @format="large"
              @description={{i18n
                "salesforce.guided_sync.segments.flair_text_help"
              }}
              @name="flair_text_property"
              @onSet={{this.setField}}
              @showOptional={{false}}
              @title={{i18n "salesforce.guided_sync.segments.flair_text"}}
              @type="select"
              as |field|
            >
              <field.Control
                @includeNone={{true}}
                @nonePlaceholder={{i18n
                  "salesforce.guided_sync.segments.flair_segment_name"
                }}
                as |select|
              >
                {{#each this.properties key="id" as |property|}}
                  <select.Option
                    @value={{property.id}}
                  >{{property.label}}</select.Option>
                {{/each}}
              </field.Control>
            </form.Field>
            <form.Field
              @format="max"
              @description={{i18n
                "salesforce.guided_sync.segments.flair_properties_help"
              }}
              @name="flair_properties"
              @showOptional={{false}}
              @title={{i18n "salesforce.guided_sync.segments.flair_properties"}}
              @type="custom"
              as |field|
            >
              <field.Control>
                <DMultiSelect
                  @compareFn={{this.compareProperties}}
                  @label={{i18n
                    "salesforce.guided_sync.segments.choose_flair_properties"
                  }}
                  @loadFn={{this.findFlairProperties}}
                  @matchTriggerWidth={{true}}
                  @onChange={{this.selectFlairProperties}}
                  @selection={{this.selectedFlairProperties}}
                >
                  <:selection as |property|>{{property.shortLabel}}</:selection>
                  <:result as |property|>
                    <span class="crm-segment-editor__property-label">
                      {{property.label}}
                      <code>{{property.name}}</code>
                    </span>
                  </:result>
                </DMultiSelect>
              </field.Control>
            </form.Field>
            <form.Field
              @format="max"
              @description={{i18n
                "salesforce.guided_sync.segments.flair_groups_help"
              }}
              @name="flair_group_ids"
              @showOptional={{false}}
              @title={{i18n "salesforce.guided_sync.segments.flair_groups"}}
              @type="custom"
              as |field|
            >
              <field.Control>
                <DMultiSelect
                  @compareFn={{this.compareGroups}}
                  @label={{i18n
                    "salesforce.guided_sync.segments.choose_flair_groups"
                  }}
                  @loadFn={{this.findFlairGroups}}
                  @matchTriggerWidth={{true}}
                  @onChange={{this.selectFlairGroups}}
                  @selection={{this.selectedFlairGroups}}
                >
                  <:selection as |group|>{{group.name}}</:selection>
                  <:result as |group|>{{group.name}}</:result>
                </DMultiSelect>
              </field.Control>
            </form.Field>
            <div class="crm-segment-editor__preview" data-test-flair-preview>
              <span class="crm-segment-editor__preview-label">{{i18n
                  "salesforce.guided_sync.segments.preview_label"
                }}</span>
              <CrmFlair @flair={{this.flairPreview}} />
            </div>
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
