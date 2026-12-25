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
import Category from "discourse/models/category";
import { eq, not, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DDropdownMenu from "discourse/ui-kit/d-dropdown-menu";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import dConcatClass from "discourse/ui-kit/helpers/d-concat-class";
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
  objectIcon,
  objectLabel,
  providerIcon,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const MAX_SCOPE_DETAILS = 3;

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
  async confirmDelete(row, closeMenu) {
    await closeMenu();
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
    const provider = record.provider || "salesforce";
    const scope = this.#scopeDetails(record);
    return {
      id: record.id,
      key: `configuration-${record.id}`,
      name: record.name,
      record,
      deleteLabel: "salesforce.guided_sync.delete_configuration",
      error: record.connection_changed && {
        icon: "link-slash",
        label: i18n("salesforce.guided_sync.connection_changed_short"),
        title: i18n("salesforce.guided_sync.connection_changed"),
      },
      status: this.#configurationStatus(record),
      details: [
        ...scope,
        {
          id: "object",
          icon: providerIcon(provider),
          label: objectLabel(provider, record.object),
          linked: scope.length > 0,
        },
        record.direction === "inbound" && {
          id: "schedule",
          icon: "far-clock",
          label: i18n(`salesforce.guided_sync.schedules.${record.schedule}`),
        },
      ].filter(Boolean),
      typeIcon: objectIcon(provider, record.object),
      typeLabel: i18n(
        `salesforce.guided_sync.types.${record.direction}_${record.kind}`
      ),
    };
  }

  #configurationStatus(record) {
    const syncedAt = record.sync_status?.last_synced_at;
    if (syncedAt) {
      return this.#syncedStatus(syncedAt);
    }
    return {
      icon: "clock",
      label: i18n("salesforce.guided_sync.not_synced"),
    };
  }

  #scopeDetails(record) {
    let scope = [];
    if (record.kind === "topics") {
      scope = [
        ...(record.category_ids ?? []).map((id) => ({
          icon: "folder",
          label: Category.findById(id)?.name ?? `#${id}`,
        })),
        ...record.tags.map((tag) => ({ icon: "tag", label: tag.name })),
      ];
    } else if (record.direction === "outbound") {
      scope = (record.groups ?? []).map((label) => ({
        icon: "user-group",
        label,
      }));
    }
    const details = scope
      .slice(0, MAX_SCOPE_DETAILS)
      .map((detail) => ({ ...detail, id: "scope" }));
    const hidden = scope.slice(MAX_SCOPE_DETAILS);
    if (hidden.length) {
      details.push({
        id: "more",
        label: i18n("salesforce.guided_sync.more_count", {
          count: hidden.length,
        }),
        title: hidden.map((detail) => detail.label).join(", "),
      });
    }
    return details;
  }

  #segmentError(segment, statusId) {
    if (statusId === "connection_changed") {
      return {
        icon: "link-slash",
        label: i18n("salesforce.guided_sync.connection_changed_short"),
        title: i18n(
          "salesforce.guided_sync.segments.errors.connection_changed"
        ),
      };
    }
    if (statusId === "error") {
      const missing = segment.missing_properties[0];
      const inCondition = Object.values(segment.conditions ?? {})
        .flat()
        .some(
          (condition) => `${condition.object}.${condition.property}` === missing
        );
      const property = propertyLabel(
        missing,
        configurationProperties(
          this.args.segmentProperties,
          segment.configuration_id
        )
      );
      return {
        icon: "triangle-exclamation",
        label: i18n(
          "salesforce.guided_sync.segments.errors.property_not_pulled_short"
        ),
        title: i18n(
          inCondition
            ? "salesforce.guided_sync.segments.errors.property_not_pulled"
            : "salesforce.guided_sync.segments.errors.flair_property_not_pulled",
          { property }
        ),
      };
    }
  }

  #segmentRow(segment) {
    const statusId = this.#segmentStatusId(segment);
    const evaluated = statusId !== "pending";
    const configuration = this.records.find(
      (record) => String(record.id) === String(segment.configuration_id)
    );
    return {
      id: segment.id,
      key: `segment-${segment.id}`,
      name: segment.name,
      record: segment,
      segment: true,
      deleteLabel: "salesforce.guided_sync.segments.delete",
      error: this.#segmentError(segment, statusId),
      status: this.#segmentStatus(segment, statusId),
      statusId,
      details: [
        {
          id: "object",
          icon: providerIcon(configuration?.provider),
          label: configuration
            ? objectLabel(configuration.provider, configuration.object)
            : segment.configuration_name,
        },
        segment.group_name && {
          id: "group",
          icon: "user-group",
          linked: true,
          label: evaluated
            ? i18n("salesforce.guided_sync.segments.group_members", {
                count: segment.member_count,
                group: segment.group_name,
              })
            : segment.group_name,
        },
        segment.flair_enabled && {
          id: "flair",
          icon: "address-card",
          label: i18n("salesforce.guided_sync.segments.flair_detail"),
        },
        evaluated &&
          !segment.group_name && {
            id: "members",
            icon: "user",
            label: i18n("salesforce.guided_sync.segments.member_count", {
              count: segment.member_count,
            }),
          },
      ].filter(Boolean),
      typeIcon: "filter",
      typeLabel: i18n("salesforce.guided_sync.types.segment"),
    };
  }

  #segmentStatus(segment, statusId) {
    if (statusId === "synced") {
      return this.#syncedStatus(segment.last_evaluated_at);
    }
    if (statusId === "pending") {
      return {
        icon: "clock",
        label: i18n("salesforce.guided_sync.segments.status_pending"),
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
    if (!segment.group_id) {
      return "unsynced";
    }
    return segment.last_evaluated_at ? "synced" : "pending";
  }

  #syncedStatus(time) {
    const date = new Date(time);
    return {
      icon: "circle-check",
      label: i18n("salesforce.guided_sync.synced_at", {
        time: relativeAge(date),
      }),
      modifier: "--success",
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
          <ul class="salesforce-sync-configurations__list">
            {{#each this.rows key="key" as |row|}}
              <li
                class="salesforce-sync-configurations__item"
                data-test-configuration={{unless row.segment row.id}}
                data-test-segment={{if row.segment row.id}}
              >
                <span
                  class="salesforce-sync-configurations__type"
                  title={{row.typeLabel}}
                >
                  {{dIcon row.typeIcon}}
                  <span class="sr-only">{{row.typeLabel}}</span>
                </span>

                <div class="salesforce-sync-configurations__body">
                  <div class="salesforce-sync-configurations__name">
                    {{row.name}}
                  </div>
                  <div class="salesforce-sync-configurations__details">
                    <div class="salesforce-sync-configurations__detail-list">
                      {{#each row.details as |detail|}}
                        <span
                          class={{dConcatClass
                            "salesforce-sync-configurations__detail"
                            (if detail.linked "--linked")
                          }}
                        >
                          {{#if detail.linked}}
                            {{dIcon
                              "arrow-right"
                              class="salesforce-sync-configurations__arrow"
                            }}
                          {{/if}}
                          <span
                            class="salesforce-sync-configurations__detail-content"
                            data-test-detail={{detail.id}}
                            title={{detail.title}}
                          >
                            {{dIcon detail.icon}}
                            <span>{{detail.label}}</span>
                          </span>
                        </span>
                      {{/each}}
                    </div>
                  </div>
                </div>

                {{#if (or row.error row.status)}}
                  <div class="salesforce-sync-configurations__status">
                    {{#if row.error}}
                      <span
                        class="salesforce-sync-configurations__state --danger"
                        data-test-row-error
                        data-test-segment-status={{row.statusId}}
                        title={{row.error.title}}
                      >
                        {{dIcon row.error.icon}}
                        <span>{{row.error.label}}</span>
                      </span>
                    {{else if row.status}}
                      <span
                        class={{dConcatClass
                          "salesforce-sync-configurations__state"
                          row.status.modifier
                        }}
                        data-test-segment-status={{row.statusId}}
                        data-test-sync-status
                        title={{row.status.title}}
                      >
                        {{dIcon row.status.icon}}
                        <span>{{row.status.label}}</span>
                      </span>
                    {{/if}}
                  </div>
                {{/if}}

                <div class="salesforce-sync-configurations__actions">
                  <DButton
                    class="btn-flat btn-small"
                    data-test-configure={{unless row.segment row.id}}
                    data-test-configure-segment={{if row.segment row.id}}
                    @action={{fn this.edit row}}
                    @icon="pencil"
                    @title="salesforce.guided_sync.edit"
                  />
                  <DMenu
                    @icon="ellipsis-vertical"
                    @identifier="crm-configuration-actions"
                    @placement="bottom-end"
                    @title={{i18n "salesforce.guided_sync.more_actions"}}
                    @triggerClass="btn-flat btn-small salesforce-sync-configurations__more"
                  >
                    <:content as |menu|>
                      <DDropdownMenu as |dropdown|>
                        <dropdown.item>
                          <DButton
                            class="btn-danger"
                            data-test-delete-configuration={{unless
                              row.segment
                              row.id
                            }}
                            data-test-delete-segment={{if row.segment row.id}}
                            @action={{fn this.confirmDelete row menu.close}}
                            @disabled={{eq this.deletingId row.id}}
                            @icon="trash-can"
                            @label={{row.deleteLabel}}
                          />
                        </dropdown.item>
                      </DDropdownMenu>
                    </:content>
                  </DMenu>
                </div>
              </li>
            {{/each}}
          </ul>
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
