import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import AdminConfigAreaCard from "discourse/admin/components/admin-config-area-card";
import AdminSectionLandingItem from "discourse/admin/components/admin-section-landing-item";
import AdminSectionLandingWrapper from "discourse/admin/components/admin-section-landing-wrapper";
import DMenu from "discourse/float-kit/components/d-menu";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { eq, not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DDropdownMenu from "discourse/ui-kit/d-dropdown-menu";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import dAgeWithTooltip from "discourse/ui-kit/helpers/d-age-with-tooltip";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import CrmDeleteSyncConfirmation from "discourse/plugins/discourse-salesforce/discourse/components/crm-delete-sync-confirmation";
import CrmInboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-inbound-sync-configuration";
import CrmOutboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-outbound-sync-configuration";
import CrmSegmentEditor from "discourse/plugins/discourse-salesforce/discourse/components/crm-segment-editor";
import {
  configurationProperties,
  createSegment,
  deleteSegment,
  propertyLabel,
  saveSegment,
  segmentForm,
  segmentPayload,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import {
  createPullConfiguration,
  createSyncConfiguration,
  mappingSaveError,
  targetLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const FLOWS = {
  outbound: {
    newKey: "new-salesforce-users",
    create: (target) => createSyncConfiguration(target),
  },
  inbound: {
    newKey: "new-crm-pull",
    create: (target) => createPullConfiguration(target),
  },
};
const NEW_SEGMENT_KEY = "new-segment";
const SEGMENT_KEY_PREFIX = "segment-";

export default class CrmSyncConfigurations extends Component {
  @service a11y;
  @service capabilities;
  @service dialog;
  @service toasts;

  @tracked deletingId;
  @tracked records = this.args.records || [];
  @tracked segments = this.args.segments || [];
  @tracked selected;

  #newMenu;

  constructor() {
    super(...arguments);
    const record = this.records.find(
      (configuration) =>
        String(configuration.id) === String(this.args.selectedId)
    );
    const direction = Object.keys(FLOWS).find(
      (name) => FLOWS[name].newKey === this.args.selectedId
    );
    const selectedId = String(this.args.selectedId ?? "");
    if (record && record.kind !== "posts") {
      this.selected = this.#editorFor(record);
    } else if (direction) {
      this.add(direction);
    } else if (selectedId === NEW_SEGMENT_KEY && this.canDefineSegments) {
      this.selected = this.#segmentEditorFor(
        createSegment(this.args.segmentConfigurations[0].id),
        NEW_SEGMENT_KEY
      );
    } else if (selectedId.startsWith(SEGMENT_KEY_PREFIX)) {
      const segment = this.segments.find(
        (item) =>
          String(item.id) === selectedId.slice(SEGMENT_KEY_PREFIX.length)
      );
      if (segment) {
        this.selected = this.#segmentEditorFor(
          segmentForm(segment),
          selectedId
        );
      }
    }
  }

  get editors() {
    return this.selected ? [this.selected] : [];
  }

  get providers() {
    return this.args.providers || [];
  }

  get credentialsConfigured() {
    return this.providers.some((provider) => provider.credentials_configured);
  }

  // Each CRM object can be pulled by one configuration.
  get pullTargets() {
    return (this.args.pullTargets || []).map((target) => ({
      ...target,
      // A pull saved for a previous CRM account does not block one for the current account.
      configured: this.records.some(
        (record) =>
          record.direction === "inbound" &&
          !record.connection_changed &&
          record.provider === target.provider &&
          record.object === target.object
      ),
    }));
  }

  get openPullTargets() {
    return this.pullTargets.filter((target) => !target.configured);
  }

  get segmentsEnabled() {
    return this.args.segments !== undefined;
  }

  get canDefineSegments() {
    return this.args.segmentConfigurations?.length > 0;
  }

  get displayRecords() {
    return this.records.map((record) => ({
      ...record,
      targetLabel: targetLabel(record.provider || "salesforce", record.object),
      scope: this.#scopeLabel(record),
      typeLabel: i18n(
        `salesforce.guided_sync.types.${record.direction}_${record.kind}`
      ),
    }));
  }

  get rows() {
    return [
      ...this.displayRecords.map((record) => ({
        ...record,
        key: `configuration-${record.id}`,
        record,
      })),
      ...this.segments.map((segment) => this.#segmentRow(segment)),
    ];
  }

  get newOptions() {
    const options = [
      {
        id: "users",
        label: "salesforce.guided_sync.send_users",
        action: () => this.#startNew(() => this.add("outbound")),
        disabled: !this.args.targets?.length,
      },
      {
        id: "pull",
        label: "salesforce.guided_sync.pull_from_crm",
        action: () => this.#startNew(() => this.add("inbound")),
        disabled: !this.openPullTargets.length,
        title:
          this.pullTargets.length && !this.openPullTargets.length
            ? "salesforce.guided_sync.pull.already_configured"
            : null,
      },
    ];
    if (this.segmentsEnabled) {
      options.push({
        id: "segment",
        label: "salesforce.guided_sync.segments.add",
        action: () => this.#startNew(this.addSegment),
        disabled: !this.canDefineSegments,
        title: this.canDefineSegments
          ? null
          : "salesforce.guided_sync.segments.requires_pull",
      });
    }
    options.push({
      id: "posts",
      label: "salesforce.guided_sync.posts_coming_soon",
      disabled: true,
    });
    return options;
  }

  @action
  registerNewMenu(api) {
    this.#newMenu = api;
  }

  @action
  add(direction) {
    const { newKey, create } = FLOWS[direction];
    if (this.args.onSelect && this.args.selectedId !== newKey) {
      this.args.onSelect(newKey);
      return;
    }
    const target =
      direction === "inbound"
        ? this.openPullTargets[0]
        : this.args.targets?.[0];
    // Every pull target already has a configuration, so there is nothing new to set up.
    if (direction === "inbound" && !target) {
      return;
    }
    this.selected = this.#editorFor(create(target), newKey);
  }

  @action
  addSegment() {
    if (this.args.onSelect && this.args.selectedId !== NEW_SEGMENT_KEY) {
      this.args.onSelect(NEW_SEGMENT_KEY);
      return;
    }
    this.selected = this.#segmentEditorFor(
      createSegment(this.args.segmentConfigurations[0].id),
      NEW_SEGMENT_KEY
    );
  }

  @action
  edit(record) {
    if (record.kind === "posts") {
      return;
    }
    if (this.args.onSelect) {
      this.args.onSelect(record.id);
      return;
    }
    this.selected = this.#editorFor(record);
  }

  @action
  editSegment(segment) {
    const key = `${SEGMENT_KEY_PREFIX}${segment.id}`;
    if (this.args.onSelect) {
      this.args.onSelect(key);
      return;
    }
    this.selected = this.#segmentEditorFor(segmentForm(segment), key);
  }

  @action
  confirmDeleteSegment(segment) {
    this.dialog.deleteConfirm({
      title: i18n("salesforce.guided_sync.segments.delete_title"),
      message: i18n("salesforce.guided_sync.segments.delete_message", {
        name: segment.name,
      }),
      confirmButtonLabel: "salesforce.guided_sync.segments.delete",
      didConfirm: () => this.deleteSegment(segment),
    });
  }

  @action
  async deleteSegment(segment) {
    try {
      await deleteSegment(segment.id);
      this.segments = this.segments.filter((item) => item.id !== segment.id);
      this.a11y.announce(i18n("salesforce.guided_sync.segments.deleted"));
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  close() {
    this.selected = null;
    this.args.onClose?.();
  }

  @action
  deleteConfiguration(record) {
    this.dialog.deleteConfirm({
      title: i18n("salesforce.guided_sync.delete_title"),
      bodyComponent: CrmDeleteSyncConfirmation,
      bodyComponentModel: record,
      confirmButtonLabel: "salesforce.guided_sync.delete_configuration",
      didConfirm: async () => {
        this.deletingId = record.id;
        try {
          await ajax(
            `/salesforce/admin/guided-sync/configurations/${record.id}.json`,
            { type: "DELETE" }
          );
          this.records = this.records.filter(
            (configuration) => configuration.id !== record.id
          );
          this.a11y.announce(i18n("salesforce.guided_sync.deleted_message"));
        } catch (error) {
          popupAjaxError(error);
        } finally {
          this.deletingId = null;
        }
      },
    });
  }

  @action
  async save(configuration) {
    try {
      const id = this.selected.configuration.id;
      const result = await ajax(
        `/salesforce/admin/guided-sync/configurations${id ? `/${id}` : ""}.json`,
        {
          type: id ? "PUT" : "POST",
          contentType: "application/json",
          data: JSON.stringify({ configuration }),
        }
      );
      this.records = [
        ...this.records.filter(
          (record) => record.id !== result.configuration.id
        ),
        result.configuration,
      ];
      this.toasts.success({
        duration: "short",
        data: { message: i18n("salesforce.guided_sync.save_success") },
      });
      this.close();
      return true;
    } catch (error) {
      const mappingError = mappingSaveError(error);
      if (mappingError) {
        return { mappingError };
      }
      popupAjaxError(error);
      return false;
    }
  }

  @action
  async saveSegment(form) {
    try {
      const segment = await saveSegment(
        this.selected.configuration.id,
        segmentPayload(form)
      );
      this.segments = [
        ...this.segments.filter((item) => item.id !== segment.id),
        segment,
      ].sort((a, b) => a.id - b.id);
      this.toasts.success({
        duration: "short",
        data: { message: i18n("salesforce.guided_sync.segments.saved") },
      });
      this.close();
      return true;
    } catch (error) {
      popupAjaxError(error);
      return false;
    }
  }

  async #startNew(start) {
    await this.#newMenu?.close();
    start();
  }

  #segmentRow(segment) {
    const properties = configurationProperties(
      this.args.segmentProperties,
      segment.configuration_id
    );
    const status = segment.connection_changed
      ? "connection_changed"
      : segment.missing_properties.length
        ? "error"
        : !segment.group_id
          ? "unsynced"
          : segment.last_evaluated_at
            ? "synced"
            : "pending";
    return {
      ...segment,
      key: `segment-${segment.id}`,
      record: segment,
      segment: true,
      status,
      hasError: status === "error" || status === "connection_changed",
      missingProperty:
        segment.missing_properties[0] &&
        propertyLabel(segment.missing_properties[0], properties),
      typeLabel: i18n("salesforce.guided_sync.types.segment"),
    };
  }

  #scopeLabel(record) {
    if (record.kind === "posts") {
      return record.category;
    }
    if (record.kind === "companies") {
      return i18n("salesforce.guided_sync.hubspot.company_scope");
    }
    if (record.direction === "inbound") {
      return i18n("salesforce.guided_sync.all_users");
    }
    return (record.groups || []).join(", ");
  }

  #editorFor(configuration, key = configuration.id) {
    return {
      key,
      configuration,
      ...(configuration.direction === "inbound"
        ? { component: CrmInboundSyncConfiguration, targets: this.pullTargets }
        : {
            component: CrmOutboundSyncConfiguration,
            targets: this.args.targets,
          }),
      groups: this.args.groups,
      onSave: this.save,
    };
  }

  #segmentEditorFor(segment, key) {
    return {
      key,
      configuration: segment,
      component: CrmSegmentEditor,
      configurations: this.args.segmentConfigurations,
      groups: this.args.segmentGroups,
      properties: this.args.segmentProperties,
      onSave: this.saveSegment,
    };
  }

  <template>
    {{#if (not this.credentialsConfigured)}}
      <AdminConfigAreaCard @heading="salesforce.guided_sync.credentials_title">
        <:content>
          <p data-test-credentials-required>{{i18n
              "salesforce.guided_sync.credentials_required"
            }}</p>
          <DButton
            class="btn-primary"
            @href="/admin/plugins/discourse-salesforce/settings"
            @label="salesforce.guided_sync.open_settings"
          />
        </:content>
      </AdminConfigAreaCard>
    {{else if this.selected}}
      {{#each this.editors key="key" as |editor|}}
        <editor.component
          @configurations={{editor.configurations}}
          @groups={{editor.groups}}
          @properties={{editor.properties}}
          @targets={{editor.targets}}
          @record={{editor.configuration}}
          @onCancel={{this.close}}
          @onSave={{editor.onSave}}
        />
      {{/each}}
    {{else}}
      <div
        class="salesforce-sync-configurations admin-config-page__main-area"
        ...attributes
      >
        <DPageSubheader
          @titleLabel={{i18n "salesforce.guided_sync.configurations_title"}}
          @descriptionLabel={{i18n
            "salesforce.guided_sync.configurations_description"
          }}
        >
          <:actions as |actions|>
            {{#if this.rows.length}}
              {{#unless this.capabilities.viewport.sm}}
                {{#each this.newOptions key="id" as |option|}}
                  <actions.Wrapped as |wrapped|>
                    <DButton
                      class={{wrapped.buttonClass}}
                      data-test-new-option={{option.id}}
                      @action={{option.action}}
                      @disabled={{option.disabled}}
                      @label={{option.label}}
                      @title={{option.title}}
                    />
                  </actions.Wrapped>
                {{/each}}
              {{else}}
                <actions.Wrapped>
                  <DMenu
                    @identifier="crm-new-setup"
                    @onRegisterApi={{this.registerNewMenu}}
                    @placement="bottom-end"
                    @triggerClass="btn-primary btn-small salesforce-sync-configurations__new"
                  >
                    <:trigger>
                      <span class="d-button-label">
                        {{i18n "salesforce.guided_sync.new"}}
                      </span>
                      {{dIcon "angle-down"}}
                    </:trigger>
                    <:content>
                      <DDropdownMenu as |dropdown|>
                        {{#each this.newOptions key="id" as |option|}}
                          <dropdown.item>
                            <DButton
                              class="btn-transparent"
                              data-test-new-option={{option.id}}
                              @action={{option.action}}
                              @disabled={{option.disabled}}
                              @label={{option.label}}
                              @title={{option.title}}
                            />
                          </dropdown.item>
                        {{/each}}
                      </DDropdownMenu>
                    </:content>
                  </DMenu>
                </actions.Wrapped>
              {{/unless}}
            {{/if}}
          </:actions>
        </DPageSubheader>

        {{#if this.rows.length}}
          <table class="d-table salesforce-sync-configurations__table">
            <thead class="d-table__header"><tr>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.configuration_name"
                  }}</th>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.configuration_type"
                  }}</th>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.crm_object"
                  }}</th>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.scope"
                  }}</th>
                <th class="d-table__header-cell"></th>
              </tr></thead>
            <tbody class="d-table__body">
              {{#each this.rows key="key" as |row|}}
                {{#if row.segment}}
                  <tr class="d-table__row" data-test-segment={{row.id}}>
                    <td class="d-table__cell --overview">
                      <div class="d-table__overview-name">{{row.name}}</div>
                      <div
                        class="salesforce-sync-configurations__status
                          {{if row.hasError '--error'}}"
                        data-test-segment-status={{row.status}}
                      >
                        {{#if (eq row.status "connection_changed")}}
                          {{dIcon "triangle-exclamation"}}
                          <span>{{i18n
                              "salesforce.guided_sync.connection_changed"
                            }}</span>
                        {{else if (eq row.status "error")}}
                          {{dIcon "triangle-exclamation"}}
                          <span>{{i18n
                              "salesforce.guided_sync.segments.errors.property_not_pulled"
                              property=row.missingProperty
                            }}</span>
                        {{else if (eq row.status "synced")}}
                          <span>{{i18n
                              "salesforce.guided_sync.segments.status_synced"
                            }}</span>
                          <span
                            class="salesforce-sync-configurations__age"
                          >{{dAgeWithTooltip row.last_evaluated_at}}</span>
                        {{else if (eq row.status "pending")}}
                          <span>{{i18n
                              "salesforce.guided_sync.segments.status_pending"
                            }}</span>
                        {{else}}
                          <span>{{i18n
                              "salesforce.guided_sync.segments.status_unsynced"
                            }}</span>
                        {{/if}}
                      </div>
                    </td>
                    <td class="d-table__cell --detail"><div
                        class="d-table__mobile-label"
                      >{{i18n
                          "salesforce.guided_sync.configuration_type"
                        }}</div><span>{{row.typeLabel}}</span></td>
                    <td
                      class="d-table__cell --detail"
                      data-test-segment-configuration
                    ><div class="d-table__mobile-label">{{i18n
                          "salesforce.guided_sync.crm_object"
                        }}</div><span>{{row.configuration_name}}</span></td>
                    <td
                      class="d-table__cell --detail"
                      data-test-configuration-scope
                    ><div class="d-table__mobile-label">{{i18n
                          "salesforce.guided_sync.scope"
                        }}</div><div
                        class="salesforce-sync-configurations__scope"
                      >
                        {{#if row.group_name}}
                          <span>{{row.group_name}}</span>
                        {{else}}
                          <span
                            class="salesforce-sync-configurations__muted"
                          >{{i18n
                              "salesforce.guided_sync.segments.no_group"
                            }}</span>
                        {{/if}}
                        <div
                          class="salesforce-sync-configurations__muted"
                          data-test-segment-members
                        >{{i18n
                            "salesforce.guided_sync.segments.member_count"
                            count=row.member_count
                          }}</div>
                      </div></td>
                    <td class="d-table__cell --controls">
                      <div class="d-table__cell-actions">
                        <DButton
                          class="btn-default btn-small"
                          data-test-configure-segment={{row.id}}
                          @action={{fn this.editSegment row.record}}
                          @icon="pencil"
                          @title="salesforce.guided_sync.edit"
                        />
                        <DButton
                          class="btn-danger btn-small"
                          data-test-delete-segment={{row.id}}
                          @action={{fn this.confirmDeleteSegment row.record}}
                          @icon="trash-can"
                          @title="salesforce.guided_sync.delete"
                        />
                      </div>
                    </td>
                  </tr>
                {{else}}
                  <tr class="d-table__row" data-test-configuration={{row.id}}>
                    <td class="d-table__cell --overview">
                      <div class="d-table__overview-name">{{row.name}}</div>
                      {{#if row.connection_changed}}
                        <div
                          class="salesforce-sync-configurations__status --error"
                        >
                          <span>{{i18n
                              "salesforce.guided_sync.connection_changed"
                            }}</span>
                        </div>
                      {{/if}}
                    </td>
                    <td class="d-table__cell --detail"><div
                        class="d-table__mobile-label"
                      >{{i18n
                          "salesforce.guided_sync.configuration_type"
                        }}</div><span>{{row.typeLabel}}</span></td>
                    <td class="d-table__cell --detail"><div
                        class="d-table__mobile-label"
                      >{{i18n "salesforce.guided_sync.crm_object"}}</div><span
                      >{{row.targetLabel}}</span></td>
                    <td
                      class="d-table__cell --detail"
                      data-test-configuration-scope
                    ><div class="d-table__mobile-label">{{i18n
                          "salesforce.guided_sync.scope"
                        }}</div><span>{{row.scope}}</span></td>
                    <td class="d-table__cell --controls">
                      <div class="d-table__cell-actions">
                        <DButton
                          class="btn-default btn-small"
                          data-test-configure={{row.id}}
                          @action={{fn this.edit row.record}}
                          @disabled={{eq row.kind "posts"}}
                          @icon="pencil"
                          @title="salesforce.guided_sync.edit"
                        />
                        <DButton
                          class="btn-danger btn-small"
                          data-test-delete-configuration={{row.id}}
                          @action={{fn this.deleteConfiguration row.record}}
                          @disabled={{eq this.deletingId row.id}}
                          @icon="trash-can"
                          @title="salesforce.guided_sync.delete"
                        />
                      </div>
                    </td>
                  </tr>
                {{/if}}
              {{/each}}
            </tbody>
          </table>
        {{else}}
          <AdminSectionLandingWrapper>
            <AdminSectionLandingItem
              @descriptionLabel="salesforce.guided_sync.users_description"
              @icon="users"
              @titleLabel="salesforce.guided_sync.send_users"
            >
              <:buttons as |buttons|>
                <buttons.Primary
                  data-test-sync-users
                  @action={{fn this.add "outbound"}}
                  @disabled={{not @targets.length}}
                  @label="salesforce.guided_sync.send_users"
                />
              </:buttons>
            </AdminSectionLandingItem>
            <AdminSectionLandingItem
              @descriptionLabel="salesforce.guided_sync.pull_description"
              @icon="address-card"
              @titleLabel="salesforce.guided_sync.pull_from_crm"
            >
              <:buttons as |buttons|>
                <buttons.Primary
                  data-test-pull-crm
                  @action={{fn this.add "inbound"}}
                  @disabled={{not this.openPullTargets.length}}
                  @label="salesforce.guided_sync.pull_from_crm"
                />
              </:buttons>
            </AdminSectionLandingItem>
            {{#if this.segmentsEnabled}}
              <AdminSectionLandingItem
                @descriptionLabel="salesforce.guided_sync.segments.card_description"
                @icon="arrow-right-arrow-left"
                @titleLabel="salesforce.guided_sync.segments.card_title"
              >
                <:buttons as |buttons|>
                  <buttons.Primary
                    data-test-define-segment
                    @action={{this.addSegment}}
                    @disabled={{not this.canDefineSegments}}
                    @label="salesforce.guided_sync.segments.add"
                    @title={{unless
                      this.canDefineSegments
                      "salesforce.guided_sync.segments.requires_pull"
                    }}
                  />
                </:buttons>
              </AdminSectionLandingItem>
            {{/if}}
            <AdminSectionLandingItem
              class="salesforce-sync-configurations__coming-soon"
              @descriptionLabel="salesforce.guided_sync.posts_description"
              @icon="comments"
              @titleLabel="salesforce.guided_sync.send_posts"
            >
              <:buttons as |buttons|>
                <buttons.Primary
                  data-test-sync-posts
                  @disabled={{true}}
                  @label="salesforce.guided_sync.posts_coming_soon"
                />
              </:buttons>
            </AdminSectionLandingItem>
          </AdminSectionLandingWrapper>
        {{/if}}
      </div>
    {{/if}}
  </template>
}
