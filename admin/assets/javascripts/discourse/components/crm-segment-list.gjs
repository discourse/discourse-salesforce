import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import AdminConfigAreaEmptyList from "discourse/admin/components/admin-config-area-empty-list";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { escapeExpression } from "discourse/lib/utilities";
import { not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DPill from "discourse/ui-kit/d-pill";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import {
  configurationProperties,
  deleteSegment,
  propertyLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import {
  CONFIGURATIONS_ROUTE,
  SEGMENTS_ROUTE,
  showProviderIcons,
  syncedStatus,
} from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import {
  providerIcon,
  providerLabel,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const NEW_ROUTE = `${SEGMENTS_ROUTE}.new`;

export default class CrmSegmentList extends Component {
  @service a11y;
  @service dialog;
  @service router;

  #segments = tracked(this.args.segments || []);

  get canDefineSegments() {
    return this.args.segmentConfigurations?.length > 0;
  }

  get rows() {
    const segments = this.#segments.value;
    const providers = segments.map((segment) => this.#provider(segment));
    const showIcons = showProviderIcons(this.args.providers, providers);
    return segments.map((segment, index) =>
      this.#row(segment, providers[index], showIcons)
    );
  }

  @action
  edit(row) {
    this.router.transitionTo(`${SEGMENTS_ROUTE}.edit`, row.id);
  }

  @action
  confirmDelete(row) {
    this.dialog.deleteConfirm({
      title: i18n("salesforce.guided_sync.segments.delete_title"),
      message: i18n("salesforce.guided_sync.segments.delete_message", {
        name: escapeExpression(row.name),
      }),
      confirmButtonLabel: "salesforce.guided_sync.segments.delete",
      didConfirm: async () => {
        try {
          await deleteSegment(row.id);
          this.#segments.value = this.#segments.value.filter(
            (segment) => segment.id !== row.id
          );
          this.a11y.announce(i18n("salesforce.guided_sync.segments.deleted"));
        } catch (error) {
          popupAjaxError(error);
        }
      },
    });
  }

  #provider(segment) {
    return this.args.configurations?.find(
      (configuration) =>
        String(configuration.id) === String(segment.configuration_id)
    )?.provider;
  }

  #row(segment, provider, showIcon) {
    const statusId = this.#statusId(segment);
    return {
      id: segment.id,
      name: segment.name,
      providerIcon: showIcon ? providerIcon(provider) : null,
      providerLabel: providerLabel(provider),
      status: this.#status(segment, statusId),
      statusId,
    };
  }

  #status(segment, statusId) {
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
                  this.args.segmentProperties || [],
                  segment.configuration_id
                )
              ),
            }
          ),
        };
      case "synced":
        return syncedStatus(segment.last_evaluated_at);
      case "pending":
        return {
          icon: "clock",
          label: i18n("salesforce.guided_sync.not_synced"),
        };
    }
  }

  #statusId(segment) {
    if (segment.connection_changed) {
      return "connection_changed";
    }
    if (segment.missing_properties?.length) {
      return "error";
    }
    return segment.last_evaluated_at ? "synced" : "pending";
  }

  <template>
    <div class="crm-segment-list admin-config-page__main-area" ...attributes>
      <DPageSubheader
        @descriptionLabel={{i18n
          "salesforce.guided_sync.segments.list_description"
        }}
        @titleLabel={{i18n "salesforce.guided_sync.segments.title"}}
      >
        <:actions as |actions|>
          {{#if this.rows.length}}
            <actions.Primary
              data-test-define-segment
              @disabled={{not this.canDefineSegments}}
              @label="salesforce.guided_sync.segments.add"
              @route={{NEW_ROUTE}}
              @title={{unless
                this.canDefineSegments
                "salesforce.guided_sync.segments.requires_pull"
              }}
            />
          {{/if}}
        </:actions>
      </DPageSubheader>

      {{#if this.rows.length}}
        <table class="d-table salesforce-configuration-table">
          <thead class="d-table__header">
            <tr>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.guided_sync.name"
                }}</th>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.guided_sync.status"
                }}</th>
              <th class="d-table__header-cell"></th>
            </tr>
          </thead>
          <tbody class="d-table__body">
            {{#each this.rows key="id" as |row|}}
              <tr class="d-table__row" data-test-segment={{row.id}}>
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
                      data-test-configure-segment={{row.id}}
                      @action={{fn this.edit row}}
                      @icon="pencil"
                      @title="salesforce.guided_sync.edit"
                    />
                    <DButton
                      class="btn-flat btn-small --danger"
                      data-test-delete-segment={{row.id}}
                      @action={{fn this.confirmDelete row}}
                      @icon="trash-can"
                      @title="salesforce.guided_sync.delete"
                    />
                  </div>
                </td>
              </tr>
            {{/each}}
          </tbody>
        </table>
      {{else if this.canDefineSegments}}
        <AdminConfigAreaEmptyList
          data-test-no-segments
          @ctaLabel="salesforce.guided_sync.segments.add"
          @ctaRoute={{NEW_ROUTE}}
          @emptyLabel="salesforce.guided_sync.segments.empty"
        />
      {{else}}
        <AdminConfigAreaEmptyList
          data-test-segments-need-pull
          @ctaLabel="salesforce.guided_sync.segments.open_data_sync"
          @ctaRoute={{CONFIGURATIONS_ROUTE}}
          @emptyLabel="salesforce.guided_sync.segments.empty_no_pull"
        />
      {{/if}}
    </div>
  </template>
}
