import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { hash } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import Form from "discourse/components/form";
import { ajax } from "discourse/lib/ajax";
import Category from "discourse/models/category";
import CategorySelector from "discourse/select-kit/components/category-selector";
import { selectKitOptions } from "discourse/select-kit/components/select-kit";
import { and, gt, or } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";
import CrmEditorSaveBar from "discourse/plugins/discourse-salesforce/discourse/components/crm-editor-save-bar";
import CrmFieldLoadError from "discourse/plugins/discourse-salesforce/discourse/components/crm-field-load-error";
import CrmPermissionStatus from "discourse/plugins/discourse-salesforce/discourse/components/crm-permission-status";
import SyncConfigurationHeading from "discourse/plugins/discourse-salesforce/discourse/components/sync-configuration-heading";
import {
  fieldLoadError,
  providerLabel,
  topicTarget,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";
import announceFieldAccess from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-field-access";
import announceMessage from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-message";

function tagParams(tags = []) {
  const tag_ids = [];
  const tag_names = [];
  for (const tag of tags) {
    if (typeof tag.id === "number") {
      tag_ids.push(tag.id);
    } else {
      tag_names.push(tag.name ?? tag);
    }
  }
  return { tag_ids, tag_names };
}

@selectKitOptions({ headerAriaLabel: null })
class TopicCategorySelector extends CategorySelector {}

export default class CrmTopicSyncConfiguration extends Component {
  @service a11y;

  @tracked selectedProvider;
  @tracked accessError;
  @tracked accessRecovered = false;
  @tracked pendingCheck;
  @tracked editedName;
  @tracked categoryIds;
  @tracked matchingCount = null;
  @tracked previewUnavailable = false;
  @tracked createContact;
  @tracked pendingCount;
  schedules = ["manual", "hourly", "daily", "weekly"].map((value) => ({
    value,
    label: i18n(
      value === "manual"
        ? "salesforce.guided_sync.no_scheduled_refresh"
        : `salesforce.guided_sync.schedules.${value}`
    ),
  }));
  tags;
  providerLabel = providerLabel;

  #convertLead;

  #form;
  #closing = false;

  constructor() {
    super(...arguments);
    this.tags = this.args.record.tags ?? [];
    this.categoryIds = this.args.record.category_ids ?? [];
    this.updateCount();
    this.createContact = Boolean(this.args.record.create_contact);
    this.#convertLead = Boolean(this.args.record.convert_lead);
    this.checkAccess();
  }

  get isNew() {
    return !this.args.record.id;
  }

  get isDirty() {
    return this.#form?.isDirty;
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
  async checkAccess() {
    const request = ajax(this.definition.accessUrl, {
      data: {
        ...(this.definition.contactLabel && {
          create_contact: this.createContact,
        }),
        ...(this.definition.convertLeadLabel &&
          this.createContact &&
          this.#convertLead && { convert_lead: true }),
      },
    }).then(() => null, fieldLoadError);
    this.pendingCheck = request;
    const error = await request;
    if (
      !this.isDestroyed &&
      !this.isDestroying &&
      request === this.pendingCheck
    ) {
      this.pendingCheck = null;
      this.accessRecovered = Boolean(this.accessError) && !error;
      this.accessError = error;
    }
  }

  @action
  setCreateContact(value, { name, set }) {
    set(name, value);
    this.createContact = value;
    if (!value && this.#convertLead) {
      this.#convertLead = false;
      set("convert_lead", false);
    }
    return this.checkAccess();
  }

  @action
  setConvertLead(value, { name, set }) {
    set(name, value);
    this.#convertLead = value;
    return this.checkAccess();
  }

  @action
  validateAccess(data, { preventSubmit, addError, removeError }) {
    removeError("category_ids");
    if (!data.category_ids?.length && !data.tags?.length) {
      addError("category_ids", {
        title: i18n("salesforce.guided_sync.case_scope"),
        message: i18n("salesforce.guided_sync.case_scope_required"),
      });
    }
    if (this.pendingCheck || this.pendingCount || this.accessError) {
      preventSubmit();
    }
  }

  get provider() {
    return this.selectedProvider ?? this.args.record.provider;
  }

  get definition() {
    return topicTarget(
      this.targets.find((target) => target.provider === this.provider)
    );
  }

  @action
  setProvider(provider, { name, set }) {
    set(name, provider);
    this.selectedProvider = provider;
    this.accessError = null;
    this.accessRecovered = false;
    this.createContact = false;
    set("create_contact", false);
    this.#convertLead = false;
    set("convert_lead", false);
    this.checkAccess();
  }

  get heading() {
    return this.isNew && !this.editedName
      ? i18n("salesforce.guided_sync.send_posts_to_crm")
      : this.title;
  }

  get title() {
    return (
      this.editedName ??
      (this.args.record.id
        ? this.args.record.name
        : i18n(this.definition.defaultName))
    );
  }

  get matchSummary() {
    if (this.matchingCount === null) {
      return;
    }
    return this.matchingCount === 0
      ? i18n("salesforce.guided_sync.case_no_matches")
      : i18n("salesforce.guided_sync.case_match_count", {
          count: this.matchingCount,
        });
  }

  @action
  setTags(tags, { name, set }) {
    set(name, tags);
    this.tags = tags;
    return this.updateCount();
  }

  get categories() {
    return this.categoryIds.map((id) => Category.findById(id) ?? { id });
  }

  @action
  setCategories(categories, { name, set }) {
    this.categoryIds = categories.map(({ id }) => id);
    set(name, this.categoryIds);
    return this.updateCount();
  }

  async updateCount() {
    this.previewUnavailable = false;
    this.matchingCount = null;
    if (!this.tags.length && !this.categoryIds.length) {
      this.pendingCount = null;
      return;
    }
    const request = ajax(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      {
        type: "POST",
        contentType: "application/json",
        data: JSON.stringify({
          category_ids: this.categoryIds,
          ...tagParams(this.tags),
        }),
      }
    ).then(
      ({ count }) => count,
      () => null
    );
    this.pendingCount = request;
    const count = await request;
    if (
      !this.isDestroying &&
      !this.isDestroyed &&
      request === this.pendingCount
    ) {
      this.pendingCount = null;
      this.matchingCount = count;
      this.previewUnavailable = count === null;
    }
  }

  get targets() {
    return this.args.record.id ? [this.args.record] : this.args.targets;
  }

  @action
  applyName(name) {
    this.#form.set("name", name);
    this.editedName = name;
  }

  @action
  registerForm(form) {
    this.#form = form;
  }

  @action
  async submitForm() {
    while (
      (this.pendingCheck || this.pendingCount) &&
      !this.isDestroying &&
      !this.isDestroyed
    ) {
      await (this.pendingCheck || this.pendingCount);
    }
    if (!this.isDestroying && !this.isDestroyed && !this.accessError) {
      return this.#form.submit();
    }
  }

  @action
  async save({
    provider,
    tags,
    category_ids,
    schedule,
    backfill,
    create_contact,
  }) {
    const saved = await this.args.onSave({
      provider,
      direction: "outbound",
      kind: "topics",
      object: this.targets.find((target) => target.provider === provider)
        .object,
      mappings: [],
      name: this.title,
      category_ids: category_ids ?? [],
      ...tagParams(tags),
      schedule,
      backfill: this.matchingCount !== 0 && Boolean(backfill),
      ...(this.definition.contactLabel && { create_contact }),
      ...(this.definition.convertLeadLabel && {
        convert_lead: Boolean(create_contact && this.#convertLead),
      }),
    });
    if (saved === true) {
      this.#form.commit();
      this.a11y.announce(i18n("salesforce.guided_sync.save_success"));
      await this.close();
    }
  }

  <template>
    <div
      class="admin-config-page__main-area crm-topic-sync-configuration"
      ...attributes
    >
      <SyncConfigurationHeading
        @editable={{@onSave}}
        @name={{this.title}}
        @onApply={{this.applyName}}
        @title={{this.heading}}
      />
      <p class="crm-topic-sync-configuration__intro">{{i18n
          "salesforce.guided_sync.crm_posts_description"
        }}</p>
      <Form
        @data={{@record}}
        @commitOnSubmit={{false}}
        @onDirtyCheck={{this.confirmLeave}}
        @onRegisterApi={{this.registerForm}}
        @onSubmit={{this.save}}
        @validate={{this.validateAccess}}
        as |form data|
      >
        {{#if (gt this.targets.length 1)}}
          <form.Field
            @name="provider"
            @onSet={{this.setProvider}}
            @type="select"
            @title={{i18n "salesforce.activity.provider"}}
            @validation="required"
            as |field|
          >
            <field.Control as |select|>
              {{#each this.targets as |target|}}
                <select.Option @value={{target.provider}}>{{this.providerLabel
                    target.provider
                  }}</select.Option>
              {{/each}}
            </field.Control>
          </form.Field>
        {{/if}}
        {{#if this.accessError}}
          <CrmFieldLoadError
            class="crm-topic-sync-configuration__access-error"
            @alert={{form.Alert}}
            @error={{this.accessError}}
            @retry={{this.checkAccess}}
            @retryDisabled={{this.pendingCheck}}
            @retryAccess={{true}}
            {{announceFieldAccess this.a11y this.accessError}}
          />
        {{/if}}
        <CrmPermissionStatus @passed={{this.accessRecovered}} />
        <section class="crm-topic-sync-configuration__section">
          <h3>{{i18n "salesforce.guided_sync.case_scope"}}</h3>
          <p class="crm-topic-sync-configuration__scope-help">{{i18n
              "salesforce.guided_sync.case_scope_help"
            }}</p>
          <form.Field
            @format="full"
            @name="category_ids"
            @type="custom"
            @onSet={{this.setCategories}}
            @title={{i18n "salesforce.guided_sync.case_categories"}}
            as |field|
          >
            <field.Control>
              <TopicCategorySelector
                @categories={{this.categories}}
                @onChange={{field.set}}
                @options={{hash
                  maximum=100
                  headerAriaLabel=(i18n
                    "salesforce.guided_sync.case_categories"
                  )
                }}
              />
            </field.Control>
          </form.Field>
          <form.Field
            @format="full"
            @name="tags"
            @helpText={{this.matchSummary}}
            @onSet={{this.setTags}}
            @title={{i18n "salesforce.guided_sync.case_tags"}}
            @type="tag-chooser"
            {{announceMessage this.matchSummary}}
            as |field|
          >
            <field.Control @allowCreate={{true}} @maximum={{100}} />
          </form.Field>
          {{#if
            (or
              this.matchingCount
              this.previewUnavailable
              (and this.pendingCount data.backfill)
            )
          }}
            <form.Field
              @name="backfill"
              @title={{i18n "salesforce.guided_sync.case_backfill"}}
              @type="checkbox"
              as |field|
            >
              <field.Control />
            </form.Field>
          {{/if}}
        </section>
        <section class="crm-topic-sync-configuration__section">
          <h3>{{i18n "salesforce.guided_sync.case_behavior"}}</h3>
          {{#if this.definition.contactLabel}}
            <form.Field
              @name="create_contact"
              @onSet={{this.setCreateContact}}
              @type="checkbox"
              @title={{i18n this.definition.contactLabel}}
              @description={{if
                this.definition.contactHelp
                (i18n this.definition.contactHelp)
              }}
              as |field|
            >
              <field.Control />
            </form.Field>
          {{/if}}
          {{#if this.createContact}}
            {{#if this.definition.convertLeadLabel}}
              <form.Field
                @name="convert_lead"
                @onSet={{this.setConvertLead}}
                @type="checkbox"
                @title={{i18n this.definition.convertLeadLabel}}
                as |field|
              >
                <field.Control />
              </form.Field>
            {{/if}}
          {{/if}}
          <form.Field
            @name="schedule"
            @title={{i18n this.definition.scheduleLabel}}
            @type="select"
            @validation="required"
            @description={{i18n this.definition.scheduleHelp}}
            as |field|
          >
            <field.Control as |select|>
              {{#each this.schedules as |schedule|}}
                <select.Option
                  @value={{schedule.value}}
                >{{schedule.label}}</select.Option>
              {{/each}}
            </field.Control>
          </form.Field>
        </section>
        <CrmEditorSaveBar
          @submitButton={{form.Submit}}
          @title={{this.title}}
          @isDirty={{this.isDirty}}
          @isNew={{this.isNew}}
          @submitLabel={{if
            this.isNew
            "salesforce.guided_sync.create_configuration"
            "salesforce.guided_sync.save_changes"
          }}
          @onSubmit={{this.submitForm}}
          @onDiscard={{if @onClose this.close}}
        />
      </Form>
    </div>
  </template>
}
