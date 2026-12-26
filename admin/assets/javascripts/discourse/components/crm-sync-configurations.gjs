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
import { longDate, relativeAge } from "discourse/lib/formatter";
import { eq, not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DDropdownMenu from "discourse/ui-kit/d-dropdown-menu";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DPill from "discourse/ui-kit/d-pill";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import CrmDeleteSyncConfirmation from "discourse/plugins/discourse-salesforce/discourse/components/crm-delete-sync-confirmation";
import {
  configurationProperties,
  deleteSegment,
  propertyLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import {
  configurationPageType,
  CONFIGURATIONS_ROUTE,
  credentialsConfigured,
  pullTargetsWithStatus,
} from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import {
  providerIcon,
  providerLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export default class CrmSyncConfigurations extends Component {
  @service a11y;
  @service capabilities;
  @service dialog;
  @service router;

  @tracked deletingId;
  @tracked records = this.args.records || [];
  @tracked segments = this.args.segments || [];

  #newMenu;

  get credentialsConfigured() {
    return credentialsConfigured(this.args.providers);
  }

  get pullTargets() {
    return pullTargetsWithStatus(this.args.pullTargets, this.records);
  }

  get openPullTargets() {
    return this.pullTargets.filter((target) => !target.configured);
  }

  get canDefineSegments() {
    return this.args.segmentConfigurations?.length > 0;
  }

  get rows() {
    return [
      ...this.records.map((record) => this.#configurationRow(record)),
      ...this.segments.map((segment) => this.#segmentRow(segment)),
    ];
  }

  get newOptions() {
    const options = [
      {
        id: "users",
        label: "salesforce.guided_sync.send_users",
        action: () => this.#startNew(() => this.add("users-push")),
        disabled: !this.args.targets?.length,
      },
      {
        id: "pull",
        label: "salesforce.guided_sync.pull_from_crm",
        action: () => this.#startNew(() => this.add("users-pull")),
        disabled: !this.openPullTargets.length,
        title:
          this.pullTargets.length && !this.openPullTargets.length
            ? "salesforce.guided_sync.pull.already_configured"
            : null,
      },
      {
        id: "segment",
        label: "salesforce.guided_sync.segments.add",
        action: () => this.#startNew(this.addSegment),
        disabled: !this.canDefineSegments,
        title: this.canDefineSegments
          ? null
          : "salesforce.guided_sync.segments.requires_pull",
      },
    ];
    if (this.args.topicTargets?.length) {
      options.push({
        id: "posts",
        label: "salesforce.guided_sync.send_posts_to_crm",
        action: () => this.#startNew(() => this.add("topics-push")),
      });
    }
    return options;
  }

  @action
  registerNewMenu(api) {
    this.#newMenu = api;
  }

  @action
  add(pageType) {
    this.router.transitionTo(`${CONFIGURATIONS_ROUTE}.${pageType}.new`);
  }

  @action
  addSegment() {
    this.router.transitionTo(`${CONFIGURATIONS_ROUTE}.segments.new`);
  }

  @action
  edit(row) {
    if (row.segment) {
      this.router.transitionTo(`${CONFIGURATIONS_ROUTE}.segments.edit`, row.id);
    } else {
      this.router.transitionTo(
        `${CONFIGURATIONS_ROUTE}.${configurationPageType(row.record)}.edit`,
        row.id
      );
    }
  }

  @action
  confirmDelete(row) {
    if (row.segment) {
      this.#confirmDeleteSegment(row.record);
    } else {
      this.#confirmDeleteConfiguration(row.record);
    }
  }

  async #startNew(start) {
    await this.#newMenu?.close();
    start();
  }

  #configurationRow(record) {
    return {
      ...this.#providerDetails(record.provider || "salesforce"),
      id: record.id,
      key: `configuration-${record.id}`,
      name: record.name,
      record,
      status: this.#configurationStatus(record),
    };
  }

  #configurationStatus(record) {
    if (record.connection_changed) {
      return {
        icon: "link-slash",
        type: "danger",
        label: i18n("salesforce.guided_sync.connection_changed_short"),
        error: i18n("salesforce.guided_sync.connection_changed_hint"),
      };
    }
    const syncedAt = record.sync_status?.last_synced_at;
    if (syncedAt) {
      return this.#syncedStatus(syncedAt);
    }
    return {
      icon: "clock",
      label: i18n("salesforce.guided_sync.not_synced"),
    };
  }

  #providerDetails(provider) {
    return {
      providerIcon: providerIcon(provider),
      providerLabel: providerLabel(provider),
    };
  }

  #segmentRow(segment) {
    const statusId = this.#segmentStatusId(segment);
    const configuration = this.records.find(
      (record) => String(record.id) === String(segment.configuration_id)
    );
    return {
      ...this.#providerDetails(configuration?.provider),
      id: segment.id,
      key: `segment-${segment.id}`,
      name: i18n("salesforce.guided_sync.segments.list_name", {
        name: segment.name,
      }),
      record: segment,
      segment: true,
      status: this.#segmentStatus(segment, statusId),
      statusId,
    };
  }

  #segmentStatus(segment, statusId) {
    switch (statusId) {
      case "connection_changed":
        return {
          icon: "link-slash",
          type: "danger",
          label: i18n("salesforce.guided_sync.connection_changed_short"),
          error: i18n(
            "salesforce.guided_sync.segments.errors.connection_changed_hint"
          ),
        };
      case "error":
        return {
          icon: "triangle-exclamation",
          type: "danger",
          label: i18n(
            "salesforce.guided_sync.segments.errors.property_not_pulled_short"
          ),
          error: i18n(
            "salesforce.guided_sync.segments.errors.property_not_pulled_hint",
            {
              property: propertyLabel(
                segment.missing_properties[0],
                configurationProperties(
                  this.args.segmentProperties,
                  segment.configuration_id
                )
              ),
            }
          ),
        };
      case "synced":
        return this.#syncedStatus(segment.last_evaluated_at);
      case "pending":
        return {
          icon: "clock",
          label: i18n("salesforce.guided_sync.not_synced"),
        };
    }
  }

  #segmentStatusId(segment) {
    if (segment.connection_changed) {
      return "connection_changed";
    }
    if (segment.missing_properties.length) {
      return "error";
    }
    return segment.last_evaluated_at ? "synced" : "pending";
  }

  #syncedStatus(time) {
    const date = new Date(time);
    return {
      label: i18n("salesforce.guided_sync.synced_at", {
        time: relativeAge(date),
      }),
      icon: "circle-check",
      type: "success",
      title: longDate(date),
    };
  }

  #confirmDeleteConfiguration(record) {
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
          this.segments = this.segments.filter(
            (segment) => String(segment.configuration_id) !== String(record.id)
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

  #confirmDeleteSegment(segment) {
    this.dialog.deleteConfirm({
      title: i18n("salesforce.guided_sync.segments.delete_title"),
      message: i18n("salesforce.guided_sync.segments.delete_message", {
        name: segment.name,
      }),
      confirmButtonLabel: "salesforce.guided_sync.segments.delete",
      didConfirm: async () => {
        try {
          await deleteSegment(segment.id);
          this.segments = this.segments.filter(
            (item) => item.id !== segment.id
          );
          this.a11y.announce(i18n("salesforce.guided_sync.segments.deleted"));
        } catch (error) {
          popupAjaxError(error);
        }
      },
    });
  }

  <template>
    {{#if this.credentialsConfigured}}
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
              {{#if this.capabilities.viewport.sm}}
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
              {{else}}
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
              {{/if}}
            {{/if}}
          </:actions>
        </DPageSubheader>

        {{#if this.rows.length}}
          <table class="d-table salesforce-configuration-table">
            <thead class="d-table__header">
              <tr>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.configuration_name"
                  }}</th>
                <th class="d-table__header-cell">{{i18n
                    "salesforce.guided_sync.status"
                  }}</th>
                <th class="d-table__header-cell"></th>
              </tr>
            </thead>
            <tbody class="d-table__body">
              {{#each this.rows key="key" as |row|}}
                <tr
                  class="d-table__row"
                  data-test-configuration={{unless row.segment row.id}}
                  data-test-segment={{if row.segment row.id}}
                >
                  <td class="d-table__cell --overview">
                    <div class="d-table__overview-name">
                      {{#if row.providerIcon}}
                        {{dIcon
                          row.providerIcon
                          translatedTitle=row.providerLabel
                        }}
                      {{/if}}
                      <span>{{row.name}}</span>
                    </div>
                  </td>
                  <td class="d-table__cell --detail">
                    <div class="d-table__mobile-label">{{i18n
                        "salesforce.guided_sync.status"
                      }}</div>
                    <div
                      class="salesforce-configuration-table__status"
                      data-test-segment-status={{row.statusId}}
                    >
                      <DPill
                        data-test-sync-status
                        title={{row.status.title}}
                        @icon={{row.status.icon}}
                        @label={{row.status.label}}
                        @type={{row.status.type}}
                      />
                      {{#if row.status.error}}
                        <div
                          class="salesforce-configuration-table__error"
                          data-test-row-error
                        >{{row.status.error}}</div>
                      {{/if}}
                    </div>
                  </td>
                  <td class="d-table__cell --controls">
                    <div class="d-table__cell-actions">
                      <DButton
                        class="btn-flat btn-small"
                        data-test-configure={{unless row.segment row.id}}
                        data-test-configure-segment={{if row.segment row.id}}
                        @action={{fn this.edit row}}
                        @icon="pencil"
                        @title="salesforce.guided_sync.edit"
                      />
                      <DButton
                        class="btn-flat btn-small --danger"
                        data-test-delete-configuration={{unless
                          row.segment
                          row.id
                        }}
                        data-test-delete-segment={{if row.segment row.id}}
                        @action={{fn this.confirmDelete row}}
                        @disabled={{eq this.deletingId row.id}}
                        @icon="trash-can"
                        @title="salesforce.guided_sync.delete"
                      />
                    </div>
                  </td>
                </tr>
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
                  @action={{fn this.add "users-push"}}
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
                  @action={{fn this.add "users-pull"}}
                  @disabled={{not this.openPullTargets.length}}
                  @label="salesforce.guided_sync.pull_from_crm"
                />
              </:buttons>
            </AdminSectionLandingItem>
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
            {{#if @topicTargets.length}}
              <AdminSectionLandingItem
                @descriptionLabel="salesforce.guided_sync.crm_posts_description"
                @icon="comments"
                @titleLabel="salesforce.guided_sync.send_posts_to_crm"
              >
                <:buttons as |buttons|>
                  <buttons.Primary
                    data-test-sync-posts
                    @action={{fn this.add "topics-push"}}
                    @label="salesforce.guided_sync.send_posts_to_crm"
                  />
                </:buttons>
              </AdminSectionLandingItem>
            {{/if}}
          </AdminSectionLandingWrapper>
        {{/if}}
      </div>
    {{else}}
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
    {{/if}}
  </template>
}
