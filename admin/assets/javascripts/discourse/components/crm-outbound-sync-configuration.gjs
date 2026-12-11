import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { cancel, next } from "@ember/runloop";
import { service } from "@ember/service";
import { trustHTML } from "@ember/template";
import Form from "discourse/components/form";
import DTooltip from "discourse/float-kit/components/d-tooltip";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import { escapeExpression } from "discourse/lib/utilities";
import GroupChooser from "discourse/select-kit/components/group-chooser";
import { eq } from "discourse/truth-helpers";
import DConditionalLoadingSpinner from "discourse/ui-kit/d-conditional-loading-spinner";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import CrmEditorSaveBar from "discourse/plugins/discourse-salesforce/discourse/components/crm-editor-save-bar";
import CrmFieldLoadError from "discourse/plugins/discourse-salesforce/discourse/components/crm-field-load-error";
import CrmFieldMenu from "discourse/plugins/discourse-salesforce/discourse/components/crm-field-menu";
import CrmPermissionStatus from "discourse/plugins/discourse-salesforce/discourse/components/crm-permission-status";
import CrmSourceMenu from "discourse/plugins/discourse-salesforce/discourse/components/crm-source-menu";
import SyncConfigurationHeading from "discourse/plugins/discourse-salesforce/discourse/components/sync-configuration-heading";
import {
  createSyncConfiguration,
  fieldLoadError,
  outboundTarget,
  targetLabel,
  updateMapping,
  USER_SYNC_SOURCES,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";
import announceFieldAccess from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-field-access";

const PREFIX = "salesforce.guided_sync";
const MAX_NAME_LENGTH = 60;

function truncateName(value, limit) {
  const characters = Array.from(value);
  if (characters.length <= limit) {
    return value;
  }
  return limit > 0 ? characters.slice(0, limit - 1).join("") + "…" : "";
}

export default class CrmOutboundSyncConfiguration extends Component {
  @service a11y;

  @tracked configuration = structuredClone(
    this.args.record || createSyncConfiguration(this.args.targets?.[0])
  );
  @tracked hasCustomName = Boolean(
    this.configuration.name && this.configuration.name !== this.defaultTitle
  );
  @tracked crmFields = [];
  @tracked customSources = [];
  @tracked fieldsTarget;
  @tracked loadingFields = false;
  @tracked fieldsError;
  @tracked accessRecovered = false;
  @tracked accessWarnings = [];
  @tracked refreshedGroups = [];
  formData = {
    ...this.configuration,
    target: `${this.configuration.provider || "salesforce"}:${this.configuration.object}`,
  };

  #closing = false;
  #fieldsRequest = 0;

  #form;
  // The row a refused save pointed at; any row edit can resolve it or shift its index.
  #savedMappingErrorPath;
  #nextMappingId =
    Math.max(
      0,
      ...this.configuration.mappings.map((mapping) => Number(mapping.id))
    ) + 1;

  #initialLoad;

  willDestroy() {
    super.willDestroy(...arguments);
    cancel(this.#initialLoad);
  }

  get isNew() {
    return !this.args.record?.id;
  }

  get isDirty() {
    return this.#form?.isDirty;
  }

  get title() {
    return this.hasCustomName ? this.configuration.name : this.defaultTitle;
  }

  get defaultTitle() {
    const groups = this.selectedGroups;
    const scope =
      groups.length === 1 ? "group" : groups.length ? "groups" : "users";
    const key = `${PREFIX}.default_names.${this.targetDefinition.translationKey}.${scope}`;
    const templateLength = Array.from(i18n(key, { group: "" })).length;
    const group = truncateName(
      groups[0]?.name || "",
      Math.max(0, MAX_NAME_LENGTH - templateLength)
    );
    return truncateName(i18n(key, { group }), MAX_NAME_LENGTH);
  }

  get groups() {
    return [...this.refreshedGroups, ...(this.args.groups || [])].reduce(
      (groups, group) => {
        if (!groups.some((item) => String(item.id) === String(group.id))) {
          groups.push({
            ...group,
            label: Number.isInteger(group.user_count)
              ? i18n(`${PREFIX}.group_option`, {
                  name: group.name,
                  count: group.user_count,
                })
              : group.name,
          });
        }
        return groups;
      },
      []
    );
  }

  get groupHelpText() {
    const link = `<a href="${getURL("/g/custom/new?source=crm")}" rel="noopener noreferrer" target="_blank" data-test-new-group-link><span>${escapeExpression(i18n(`${PREFIX}.new_group`))}</span></a>`;
    return trustHTML(i18n(`${PREFIX}.new_group_help`, { create_link: link }));
  }

  get selectedGroups() {
    return this.configuration.group_ids.map(
      (id, index) =>
        this.groups.find((group) => String(group.id) === String(id)) || {
          id,
          name: this.configuration.groups[index],
        }
    );
  }

  get backfillLabel() {
    const count =
      this.configuration.group_ids.length === 1
        ? this.groups.find(
            (group) =>
              String(group.id) === String(this.configuration.group_ids[0])
          )?.user_count
        : null;
    return Number.isInteger(count)
      ? i18n(`${PREFIX}.backfill`, { count })
      : i18n(`${PREFIX}.backfill_without_count`);
  }

  get targetDefinition() {
    return outboundTarget(
      this.configuration.provider || "salesforce",
      this.configuration.object
    );
  }

  get emailField() {
    return this.targetDefinition.emailField;
  }

  get providerName() {
    return this.targetDefinition.name;
  }

  get target() {
    return `${this.configuration.provider || "salesforce"}:${this.configuration.object}`;
  }

  get targets() {
    return (this.args.targets || []).map((target) => ({
      ...target,
      id: `${target.provider}:${target.object}`,
      label: targetLabel(target.provider, target.object),
    }));
  }

  get fields() {
    return this.crmFields.filter((field) => field.id !== this.emailField);
  }

  get mappingWarnings() {
    if (this.fieldsTarget !== this.target) {
      return [];
    }
    const warnings = [];
    for (const { destination } of this.configuration.mappings) {
      if (!destination) {
        continue;
      }
      const field = this.crmFields.find((item) => item.id === destination);
      if (!field) {
        warnings.push(
          i18n(`${PREFIX}.errors.unavailable`, { fields: destination })
        );
      } else if (field.createable === false || field.updateable === false) {
        const key = field.createable === false ? "on_create" : "on_update";
        warnings.push(i18n(`${PREFIX}.${key}`, { field: destination }));
      }
    }
    return warnings;
  }

  get sources() {
    return [
      ...USER_SYNC_SOURCES.map((source) => ({
        ...source,
        label: i18n(`${PREFIX}.sources.${source.id}`),
      })),
      ...this.customSources.map((source) => ({
        ...source,
        group: "custom",
        label: source.name,
      })),
    ];
  }

  get scheduleTiming() {
    return i18n(`${PREFIX}.schedule_timing.${this.configuration.schedule}`);
  }

  get submitLabel() {
    if (!this.isNew) {
      return `${PREFIX}.save_changes`;
    }
    return this.configuration.backfill
      ? `${PREFIX}.create_and_send`
      : `${PREFIX}.create_configuration`;
  }

  @action
  async refreshGroups() {
    try {
      const result = await ajax("/salesforce/admin/guided-sync/groups.json");
      this.refreshedGroups = result.groups;
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  selectGroups(groupIds) {
    const known = [...this.groups, ...this.selectedGroups];
    const names = groupIds.map(
      (id) => known.find((group) => String(group.id) === String(id))?.name
    );
    this.#form.set("group_ids", groupIds);
    this.configuration = {
      ...this.configuration,
      group_ids: groupIds,
      groups: names,
    };
  }

  @action
  addMapping() {
    this.#setMappings([
      ...this.configuration.mappings,
      {
        id: this.#nextMappingId++,
        source: "",
        destination: "",
        policy: "overwrite",
      },
    ]);
  }

  @action
  validateConfiguration(data, { addError, removeError }) {
    removeError("mappings");
    if (
      this.fieldsError ||
      this.loadingFields ||
      this.fieldsTarget !== this.target
    ) {
      addError("target", {
        title: i18n(`${PREFIX}.target`),
        message:
          this.fieldsError?.message || i18n(`${PREFIX}.errors.loading_fields`),
      });
      return;
    }
    const required = this.targetDefinition.requiredFields;
    for (const field of required) {
      if (!data.mappings.some((mapping) => mapping.destination === field)) {
        addError("mappings", {
          title: i18n(`${PREFIX}.mapping_title`),
          message: i18n(`${PREFIX}.errors.required_field`, { field }),
        });
      }
    }
  }

  @action
  validateSource(name, value, { addError }) {
    if (value && !this.sources.some((source) => source.id === value)) {
      addError(name, {
        title: i18n(`${PREFIX}.discourse_field`),
        message: i18n(`${PREFIX}.errors.source_unavailable`),
      });
    }
  }

  @action
  validateDestination(name, value, { data, addError }) {
    if (!value || this.loadingFields || this.fieldsError) {
      return;
    }
    const field = this.crmFields.find((candidate) => candidate.id === value);
    let message;
    if (!field) {
      message = i18n(`${PREFIX}.errors.unavailable`, { fields: value });
    } else {
      const mapping = data.mappings[Number(name.split(".")[1])];
      const source = this.sources.find(
        (candidate) => candidate.id === mapping.source
      );
      if (source && source.type !== field.type) {
        message = i18n(`${PREFIX}.errors.incompatible`, {
          source: source.label,
          source_type: source.type,
          destination: field.id,
          destination_type: field.type,
        });
      }
    }
    if (message) {
      addError(name, { title: i18n(`${PREFIX}.salesforce_field`), message });
    }
  }

  @action
  validateStaticValue(name, value, { addError }) {
    if (value === null || value === undefined || value === "") {
      return;
    }
    if (typeof value !== "string" || !value.trim() || value.length > 1000) {
      addError(name, {
        title: i18n(`${PREFIX}.static_value`),
        message: i18n(`${PREFIX}.errors.static_value`),
      });
    }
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
    const result = await this.args.onSave({
      ...this.configuration,
      name: this.title,
    });
    if (result === true) {
      this.#form.commit();
      this.a11y.announce(i18n(`${PREFIX}.save_success`));
      await this.close();
    } else if (result?.mappingError) {
      const { index, message } = result.mappingError;
      this.#savedMappingErrorPath = `mappings.${index}.destination`;
      this.#form.addError(this.#savedMappingErrorPath, {
        title: i18n(`${PREFIX}.salesforce_field`),
        message,
      });
    }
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
  async refreshFields(force = false) {
    const object = this.configuration.object;
    const provider = this.configuration.provider || "salesforce";
    const target = this.target;
    const request = ++this.#fieldsRequest;
    const retryingAccess =
      force &&
      Boolean(
        this.fieldsError?.help ||
        this.accessWarnings.length ||
        this.mappingWarnings.length
      );
    this.accessRecovered = false;
    this.loadingFields = true;
    this.fieldsError = null;
    this.accessWarnings = [];
    this.crmFields = [];
    this.fieldsTarget = null;
    try {
      const url = this.targetDefinition.metadataUrl;
      const result = await ajax(url, {
        data: { provider, object, refresh: force },
      });
      if (
        this.isDestroying ||
        this.isDestroyed ||
        request !== this.#fieldsRequest ||
        target !== this.target
      ) {
        return;
      }
      this.accessWarnings = result.access_warnings || [];
      this.customSources = result.custom_sources || [];
      this.crmFields = result.fields.map((field) => ({
        id: field.name,
        createable: field.createable,
        updateable: field.updateable,
        label: field.label || field.name,
        custom: field.custom,
        type: ["int", "double", "currency", "percent"].includes(field.type)
          ? "number"
          : ["date", "datetime"].includes(field.type)
            ? "date"
            : [
                  "string",
                  "textarea",
                  "email",
                  "phone",
                  "url",
                  "picklist",
                  "multipicklist",
                  "combobox",
                  "encryptedstring",
                ].includes(field.type)
              ? "text"
              : field.type,
      }));
      this.fieldsTarget = target;
      this.#form.removeError("target");
      if (this.crmFields.length === 0) {
        this.fieldsError = { message: i18n(`${PREFIX}.fields_not_writable`) };
      } else {
        this.accessRecovered =
          retryingAccess &&
          !this.accessWarnings.length &&
          !this.mappingWarnings.length;
      }
    } catch (error) {
      if (
        !this.isDestroying &&
        !this.isDestroyed &&
        request === this.#fieldsRequest &&
        target === this.target
      ) {
        this.fieldsError = fieldLoadError(error);
      }
    } finally {
      if (
        !this.isDestroying &&
        !this.isDestroyed &&
        request === this.#fieldsRequest
      ) {
        this.loadingFields = false;
      }
    }
  }

  @action
  applyName(value) {
    this.#form?.set("name", value);
    this.hasCustomName = value !== this.defaultTitle;
    this.configuration = { ...this.configuration, name: value };
  }

  @action
  registerForm(form) {
    this.#form = form;
    this.#initialLoad = next(this, () => {
      this.refreshFields();
    });
  }

  @action
  removeMapping(index) {
    this.#setMappings(
      this.configuration.mappings.filter(
        (mapping, mappingIndex) => mappingIndex !== index
      )
    );
  }

  @action
  setConfiguration(value, { name, set }) {
    set(name, value);
    this.configuration = { ...this.configuration, [name]: value };
    if (name === "target") {
      const target = this.targets.find((item) => item.id === value);
      if (!target) {
        return;
      }
      const providerChanged =
        target.provider !== (this.configuration.provider || "salesforce");
      this.#form.set("provider", target.provider);
      this.#form.set("object", target.object);
      this.configuration = {
        ...this.configuration,
        provider: target.provider,
        object: target.object,
      };
      const mappings = providerChanged
        ? this.targetDefinition.createMappings()
        : this.targetDefinition.adaptMappings?.(
            this.configuration.mappings,
            this.#nextMappingId
          ) || this.configuration.mappings;
      this.#setMappings(mappings);
      this.#nextMappingId =
        Math.max(0, ...mappings.map((mapping) => Number(mapping.id))) + 1;
      this.refreshFields();
    }
  }

  @action
  setMapping(property, value, { index }) {
    this.#setMappings(
      updateMapping(this.configuration, index, property, value)
    );
  }

  #setMappings(mappings) {
    if (this.#savedMappingErrorPath) {
      this.#form?.removeError(this.#savedMappingErrorPath);
      this.#savedMappingErrorPath = null;
    }
    this.#form?.set("mappings", mappings);
    this.configuration = { ...this.configuration, mappings };
  }

  <template>
    <div
      class="salesforce-sync-configuration admin-config-page__main-area"
      ...attributes
    >
      <SyncConfigurationHeading
        class="salesforce-sync-configuration__heading"
        @editable={{@onSave}}
        @onApply={{this.applyName}}
        @title={{this.title}}
      />
      <p>{{i18n "salesforce.guided_sync.description"}}</p>

      <Form
        class="salesforce-sync-configuration__form"
        @data={{this.formData}}
        @commitOnSubmit={{false}}
        @onDirtyCheck={{this.confirmLeave}}
        @onRegisterApi={{this.registerForm}}
        @onSubmit={{this.save}}
        @validate={{this.validateConfiguration}}
        @validateOn="submit"
        as |form|
      >
        <form.Section
          @subtitle={{i18n "salesforce.guided_sync.behavior_description"}}
          @title={{i18n "salesforce.guided_sync.behavior_title"}}
        >
          <form.Field
            @format="full"
            @name="backfill"
            @onSet={{this.setConfiguration}}
            @title={{this.backfillLabel}}
            @type="checkbox"
            as |field|
          >
            <field.Control />
          </form.Field>
          <form.Field
            class="salesforce-sync-configuration__schedule"
            @description={{this.scheduleTiming}}
            @name="schedule"
            @onSet={{this.setConfiguration}}
            @title={{i18n "salesforce.guided_sync.schedule"}}
            @tooltip={{i18n "salesforce.guided_sync.schedule_help"}}
            @type="select"
            @validation="required"
            as |field|
          >
            <field.Control as |select|>
              <select.Option @value="hourly">{{i18n
                  "salesforce.guided_sync.schedules.hourly"
                }}</select.Option>
              <select.Option @value="daily">{{i18n
                  "salesforce.guided_sync.schedules.daily"
                }}</select.Option>
              <select.Option @value="weekly">{{i18n
                  "salesforce.guided_sync.schedules.weekly"
                }}</select.Option>
              <select.Option @value="manual">{{i18n
                  "salesforce.guided_sync.schedules.manual"
                }}</select.Option>
            </field.Control>
          </form.Field>
        </form.Section>
        <form.Section
          @subtitle={{i18n "salesforce.guided_sync.scope_description"}}
          @title={{i18n "salesforce.guided_sync.scope_title"}}
          {{announceFieldAccess
            this.a11y
            this.fieldsError
            this.accessWarnings
            this.mappingWarnings
          }}
        >
          <form.Field
            @format="full"
            @helpText={{this.groupHelpText}}
            @name="group_ids"
            @title={{i18n "salesforce.guided_sync.group"}}
            @type="custom"
            @validation="required"
            as |field|
          >
            <field.Control>
              <GroupChooser
                @content={{this.groups}}
                @onChange={{this.selectGroups}}
                @onOpen={{this.refreshGroups}}
                @value={{this.configuration.group_ids}}
              />
            </field.Control>
          </form.Field>
          <form.Field
            @disabled={{@record.id}}
            @name="target"
            @onSet={{this.setConfiguration}}
            @title={{i18n "salesforce.guided_sync.target"}}
            @type="select"
            @validation="required"
            as |field|
          >
            <field.Control as |select|>
              {{#each this.targets key="id" as |target|}}
                <select.Option
                  @value={{target.id}}
                >{{target.label}}</select.Option>
              {{/each}}
            </field.Control>
          </form.Field>
          {{#each this.accessWarnings as |warning|}}
            <form.Alert @type="warning">{{warning}}</form.Alert>
          {{/each}}
          {{#each this.mappingWarnings as |warning|}}
            <form.Alert @type="warning">{{warning}}</form.Alert>
          {{/each}}
          <CrmPermissionStatus @passed={{this.accessRecovered}} />
          <form.Container
            @direction="column"
            @format="full"
            @subtitle={{i18n "salesforce.guided_sync.mapping_description"}}
            @title={{i18n "salesforce.guided_sync.mapping_title"}}
          >
            <DConditionalLoadingSpinner
              class="salesforce-sync-configuration__mappings"
              data-test-fields-loading
              aria-busy={{this.loadingFields}}
              @condition={{this.loadingFields}}
            >
              {{#if this.fieldsError}}
                <CrmFieldLoadError
                  @alert={{form.Alert}}
                  @error={{this.fieldsError}}
                  @retry={{fn this.refreshFields true}}
                />
              {{else}}
                <div class="salesforce-sync-configuration__mapping-headings">
                  <span>{{i18n "salesforce.guided_sync.discourse_field"}}</span>
                  <span></span>
                  <span>{{i18n
                      "salesforce.guided_sync.salesforce_field"
                    }}</span>
                  <span>{{i18n "salesforce.guided_sync.existing_value"}}
                    <DTooltip
                      aria-label={{i18n
                        "salesforce.guided_sync.existing_value"
                      }}
                      @icon="far-circle-question"
                      @identifier="salesforce-field-policy"
                    >
                      <:content>{{i18n
                          "salesforce.guided_sync.policy_help"
                        }}</:content>
                    </DTooltip>
                  </span>
                </div>
                <div class="salesforce-sync-configuration__locked-mapping">
                  <span>
                    {{dIcon "lock"}}
                    <span>{{i18n "salesforce.guided_sync.email"}}</span>
                    <DTooltip
                      aria-label={{i18n "salesforce.guided_sync.matching_help"}}
                      @icon="far-circle-question"
                      @identifier="salesforce-push-matching"
                    >
                      <:content>{{i18n
                          "salesforce.guided_sync.matching_help"
                        }}</:content>
                    </DTooltip>
                  </span>
                  <span
                    class="salesforce-sync-configuration__mapping-arrow"
                  >{{dIcon "arrow-right"}}</span>
                  <code>{{this.emailField}}</code>
                  <span>{{i18n "salesforce.guided_sync.fixed_mapping"}}</span>
                </div>
                <form.Collection
                  id="control-mappings"
                  @name="mappings"
                  as |collection index mapping|
                >
                  <div
                    class="salesforce-sync-configuration__mapping-row"
                    data-test-mapping={{mapping.id}}
                  >
                    <div class="salesforce-sync-configuration__mapping-source">
                      <collection.Field
                        @name="source"
                        @onSet={{fn this.setMapping "source"}}
                        @validate={{this.validateSource}}
                        @title={{i18n "salesforce.guided_sync.discourse_field"}}
                        @type="menu"
                        @validation="required"
                        as |field|
                      >
                        <CrmSourceMenu
                          @control={{field.Control}}
                          @sources={{this.sources}}
                          @value={{mapping.source}}
                        />
                      </collection.Field>
                      {{#if (eq mapping.source "static")}}
                        <collection.Field
                          @name="value"
                          @showTitle={{false}}
                          @onSet={{fn this.setMapping "value"}}
                          @validate={{this.validateStaticValue}}
                          @title={{i18n "salesforce.guided_sync.static_value"}}
                          @type="input"
                          @validation="required"
                          as |field|
                        >
                          <field.Control
                            aria-label={{i18n
                              "salesforce.guided_sync.static_value"
                            }}
                            maxlength="1000"
                            placeholder={{i18n
                              "salesforce.guided_sync.static_value"
                            }}
                          />
                        </collection.Field>
                      {{/if}}
                    </div>
                    <span
                      class="salesforce-sync-configuration__mapping-arrow"
                    >{{dIcon "arrow-right"}}</span>
                    <collection.Field
                      @description={{if
                        mapping.moved
                        (i18n "salesforce.guided_sync.field_moved")
                      }}
                      @name="destination"
                      @onSet={{fn this.setMapping "destination"}}
                      @validate={{this.validateDestination}}
                      @title={{i18n "salesforce.guided_sync.salesforce_field"}}
                      @type="menu"
                      @validation="required"
                      as |field|
                    >
                      <CrmFieldMenu
                        @control={{field.Control}}
                        @value={{mapping.destination}}
                        @fields={{this.fields}}
                        @mappings={{this.configuration.mappings}}
                        @mappingId={{mapping.id}}
                        @sources={{this.sources}}
                      />
                    </collection.Field>
                    <collection.Field
                      @name="policy"
                      @onSet={{fn this.setMapping "policy"}}
                      @title={{i18n "salesforce.guided_sync.existing_value"}}
                      @type="select"
                      @validation="required"
                      as |field|
                    >
                      <field.Control as |select|>
                        <select.Option
                          @value="keep"
                        >{{this.providerName}}</select.Option>
                        <select.Option @value="overwrite">{{i18n
                            "salesforce.guided_sync.overwrite"
                          }}</select.Option>
                      </field.Control>
                    </collection.Field>
                    <form.Button
                      class="btn-transparent salesforce-sync-configuration__remove"
                      data-test-remove-mapping={{mapping.id}}
                      @action={{fn this.removeMapping index}}
                      @icon="trash-can"
                      @title="salesforce.guided_sync.remove_mapping"
                    />
                  </div>
                </form.Collection>
                <div class="salesforce-sync-configuration__mapping-actions">
                  <form.Button
                    class="btn-flat"
                    data-test-add-mapping
                    @action={{this.addMapping}}
                    @icon="plus"
                    @label="salesforce.guided_sync.add_mapping"
                  />
                  <form.Button
                    class="btn-flat"
                    data-test-refresh-fields
                    @action={{fn this.refreshFields true}}
                    @disabled={{this.loadingFields}}
                    @icon="arrows-rotate"
                    @label="salesforce.guided_sync.refresh_fields"
                  />
                </div>
              {{/if}}
            </DConditionalLoadingSpinner>
          </form.Container>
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
