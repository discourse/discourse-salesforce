import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import { cancel, next } from "@ember/runloop";
import { service } from "@ember/service";
import Form from "discourse/components/form";
import { ajax } from "discourse/lib/ajax";
import { and, not } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";
import CrmEditorSaveBar from "discourse/plugins/discourse-salesforce/discourse/components/crm-editor-save-bar";
import CrmPermissionStatus from "discourse/plugins/discourse-salesforce/discourse/components/crm-permission-status";
import CrmPullMappings from "discourse/plugins/discourse-salesforce/discourse/components/crm-pull-mappings";
import SyncConfigurationHeading from "discourse/plugins/discourse-salesforce/discourse/components/sync-configuration-heading";
import {
  createPullConfiguration,
  fieldLoadError,
  pullTarget,
  pullTargetLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";
import announceFieldAccess from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-field-access";

const PREFIX = "salesforce.guided_sync.pull";
const FORM_ONLY = ["target", "pull_mappings"];

function emptyList() {
  return { items: [], loaded: false, loading: false, error: null };
}

function row(id, mapping = {}) {
  return {
    id,
    source: mapping.source || "",
    destination: mapping.destination || "",
    policy: mapping.policy || "overwrite",
  };
}

function formConfiguration(record) {
  const configuration = structuredClone(record);
  configuration.target = `${record.provider}:${record.object}`;
  configuration.pull_mappings = record.mappings.map((mapping, index) =>
    row(index + 1, mapping)
  );
  return configuration;
}

// Pulls one CRM object into Discourse.
export default class CrmInboundSyncConfiguration extends Component {
  @service a11y;

  @tracked
  configuration = formConfiguration(
    this.args.record ||
      createPullConfiguration(
        this.args.targets?.find((target) => !target.configured)
      )
  );
  @tracked fields = emptyList();
  @tracked destinations = [];
  @tracked
  hasCustomName = Boolean(
    this.configuration.name && this.configuration.name !== this.defaultTitle
  );
  formData = this.configuration;

  #closing = false;
  #form;
  // The row a refused save pointed at; any row edit can resolve it or shift its index.
  #savedMappingErrorPath;
  #initialLoad;
  #fieldsRequest = 0;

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

  get target() {
    return pullTarget(this.configuration.provider, this.configuration.object);
  }

  get defaultTitle() {
    return i18n(`${PREFIX}.default_names.${this.target.translationKey}`);
  }

  get title() {
    return this.hasCustomName ? this.configuration.name : this.defaultTitle;
  }

  get accessWarnings() {
    if (!this.fields.loaded || this.fields.loading) {
      return [];
    }
    const missing = this.configuration.pull_mappings
      .map((mapping) => mapping.source)
      .filter(
        (source) =>
          source && !this.fields.items.some((field) => field.id === source)
      );
    const warnings = this.fields.accessWarnings;
    return missing.length
      ? [
          ...warnings,
          i18n("salesforce.guided_sync.errors.unavailable", {
            fields: missing.join(", "),
          }),
        ]
      : warnings;
  }

  get targetDescription() {
    return i18n(this.target.description || `${PREFIX}.mapping_description`);
  }

  get targets() {
    return (this.args.targets || []).map((target) => {
      const label = pullTargetLabel(target.provider, target.object);
      return {
        ...target,
        id: `${target.provider}:${target.object}`,
        label: target.configured
          ? `${label} (${i18n(`${PREFIX}.already_configured`)})`
          : label,
      };
    });
  }

  get selectedTargetLabel() {
    return pullTargetLabel(
      this.configuration.provider,
      this.configuration.object
    );
  }

  get scheduleTiming() {
    return i18n(`${PREFIX}.schedule_timing.${this.configuration.schedule}`);
  }

  get submitLabel() {
    if (!this.isNew) {
      return "salesforce.guided_sync.save_changes";
    }
    return this.configuration.backfill
      ? `${PREFIX}.create_and_pull`
      : "salesforce.guided_sync.create_configuration";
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
    this.#initialLoad = next(this, () => this.refreshFields());
  }

  @action
  async refreshFields(force = false) {
    const { provider, object } = this.configuration;
    const request = ++this.#fieldsRequest;
    const outdated = () =>
      this.isDestroying ||
      this.isDestroyed ||
      request !== this.#fieldsRequest ||
      provider !== this.configuration.provider ||
      object !== this.configuration.object;
    const retryingAccess =
      force && Boolean(this.fields.error?.help || this.accessWarnings.length);
    this.fields = {
      ...this.fields,
      loading: true,
      error: null,
      accessRecovered: false,
    };
    try {
      const result = await ajax(this.target.metadataUrl, {
        data: { object, direction: "inbound", refresh: force },
      });
      if (outdated()) {
        return;
      }
      this.destinations = result.destinations || [];
      if (this.isNew) {
        this.#dropUnavailableDestinations();
      }
      this.fields = {
        ...emptyList(),
        // The server gives every field the generic type that decides where it can be copied.
        items: this.target.fields(result).map((field) => ({
          id: field.name,
          label: field.label || field.name,
          type: field.source_type,
          custom: field.custom,
        })),
        accessWarnings: result.access_warnings || [],
        loaded: true,
        accessRecovered: retryingAccess,
      };
      this.#form.removeError("pull_mappings");
    } catch (error) {
      if (!outdated()) {
        this.fields = {
          ...emptyList(),
          error: fieldLoadError(error),
        };
      }
    }
  }

  @action
  setRows(pullMappings) {
    if (this.#savedMappingErrorPath) {
      this.#form.removeError(this.#savedMappingErrorPath);
      this.#savedMappingErrorPath = null;
    }
    this.#form.set("pull_mappings", pullMappings);
    this.configuration = {
      ...this.configuration,
      pull_mappings: pullMappings,
    };
  }

  @action
  setConfiguration(value, { name, set }) {
    set(name, value);
    this.configuration = { ...this.configuration, [name]: value };
  }

  @action
  selectTarget(value, { set }) {
    const target = this.targets.find((item) => item.id === value);
    if (!target || target.configured) {
      return;
    }
    set("target", value);
    const created = formConfiguration({
      ...createPullConfiguration(target),
      schedule: this.configuration.schedule,
      backfill: this.configuration.backfill,
    });
    for (const name of ["provider", "object", "kind", "pull_mappings"]) {
      this.#form.set(name, created[name]);
    }
    this.configuration = { ...this.configuration, ...created };
    this.fields = emptyList();
    this.destinations = [];
    this.refreshFields();
  }

  @action
  validateConfiguration(data, { addError, removeError }) {
    removeError("pull_mappings");
    const fields = this.fields;
    if (
      data.pull_mappings.length &&
      (fields.error || fields.loading || !fields.loaded)
    ) {
      addError("pull_mappings", {
        title: i18n(`${PREFIX}.mapping_title`),
        message: fields.error?.message || i18n(`${PREFIX}.loading_fields`),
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
    const result = await this.args.onSave(this.#payload());
    if (result === true) {
      this.#form.commit();
      this.a11y.announce(i18n("salesforce.guided_sync.save_success"));
      await this.close();
    } else if (result?.mappingError) {
      const { index, message } = result.mappingError;
      this.#savedMappingErrorPath = `pull_mappings.${index}.destination`;
      this.#form.addError(this.#savedMappingErrorPath, {
        title: i18n("salesforce.guided_sync.discourse_field"),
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

  #payload() {
    const configuration = { ...this.configuration };
    const pullMappings = configuration.pull_mappings;
    for (const formOnly of FORM_ONLY) {
      delete configuration[formOnly];
    }
    const mappings = pullMappings.map(
      ({ source, destination, policy }, index) => ({
        id: index + 1,
        object: configuration.object,
        source,
        ...(destination ? { destination, policy } : {}),
      })
    );
    return { ...configuration, name: this.title, mappings };
  }

  // A default row can name a field this site cannot fill, such as a name set by the login provider.
  #dropUnavailableDestinations() {
    const offered = new Set(this.destinations.map(({ id }) => id));
    const unavailable = (pullMapping) =>
      pullMapping.destination && !offered.has(pullMapping.destination);
    if (!this.configuration.pull_mappings.some(unavailable)) {
      return;
    }
    const untouched = !this.isDirty;
    this.setRows(
      this.configuration.pull_mappings.map((pullMapping) =>
        unavailable(pullMapping)
          ? { ...pullMapping, destination: "" }
          : pullMapping
      )
    );
    if (untouched) {
      this.#form.commit();
    }
  }

  <template>
    <div
      class="crm-pull-configuration admin-config-page__main-area"
      ...attributes
    >
      <SyncConfigurationHeading
        @editable={{@onSave}}
        @onApply={{this.applyName}}
        @title={{this.title}}
      />
      <p>{{i18n "salesforce.guided_sync.pull.description"}}</p>

      <Form
        class="crm-pull-configuration__form"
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
          data-test-pull-behavior
          @subtitle={{unless
            this.target.storeOnly
            (i18n "salesforce.guided_sync.pull.user_pull_note")
          }}
          @title={{i18n "salesforce.guided_sync.pull.behavior_title"}}
        >
          <form.Field
            @name="backfill"
            @onSet={{this.setConfiguration}}
            @title={{i18n "salesforce.guided_sync.pull.backfill"}}
            @type="checkbox"
            as |field|
          >
            <field.Control />
          </form.Field>
          <form.Field
            @description={{this.scheduleTiming}}
            @name="schedule"
            @onSet={{this.setConfiguration}}
            @title={{i18n "salesforce.guided_sync.pull.schedule"}}
            @tooltip={{i18n "salesforce.guided_sync.pull.schedule_help"}}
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
          @subtitle={{this.targetDescription}}
          @title={{i18n "salesforce.guided_sync.pull.what_title"}}
          {{announceFieldAccess
            this.a11y
            this.fields.error
            this.accessWarnings
          }}
        >
          <form.Field
            @disabled={{@record.id}}
            @name="target"
            @onSet={{this.selectTarget}}
            @title={{i18n "salesforce.guided_sync.pull_target"}}
            @type="menu"
            @validation="required"
            as |field|
          >
            <field.Control @selection={{this.selectedTargetLabel}} as |menu|>
              {{#each this.targets key="id" as |target|}}
                <menu.Item
                  data-test-pull-target={{target.id}}
                  disabled={{target.configured}}
                  @value={{target.id}}
                >{{target.label}}</menu.Item>
              {{/each}}
            </field.Control>
          </form.Field>
          {{#each this.accessWarnings as |warning|}}
            <form.Alert @type="warning">{{warning}}</form.Alert>
          {{/each}}
          <CrmPermissionStatus
            @passed={{and
              this.fields.accessRecovered
              (not this.accessWarnings.length)
            }}
          />
          <form.Container
            @direction="column"
            @format="full"
            @title={{i18n "salesforce.guided_sync.mapping_title"}}
          >
            <CrmPullMappings
              @destinations={{this.destinations}}
              @emailField={{this.target.emailField}}
              @error={{this.fields.error}}
              @fields={{this.fields.items}}
              @form={{form}}
              @loading={{this.fields.loading}}
              @name="pull_mappings"
              @onChange={{this.setRows}}
              @onRefresh={{this.refreshFields}}
              @providerName={{this.target.name}}
              @rows={{this.configuration.pull_mappings}}
              @storeOnly={{this.target.storeOnly}}
            />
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
