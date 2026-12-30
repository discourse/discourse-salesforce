import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { escapeExpression } from "discourse/lib/utilities";
import DButton from "discourse/ui-kit/d-button";
import DPageSubheader from "discourse/ui-kit/d-page-subheader";
import DPill from "discourse/ui-kit/d-pill";
import dFormatDate from "discourse/ui-kit/helpers/d-format-date";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import {
  deleteCardTemplate,
  propertyName,
  TEMPLATES_ROUTE,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";
import { CONFIGURATIONS_ROUTE } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

const EDIT_ROUTE = `${TEMPLATES_ROUTE}.edit`;
const NEW_ROUTE = `${TEMPLATES_ROUTE}.new`;

export default class CrmCardTemplates extends Component {
  @service a11y;
  @service dialog;
  @service router;

  get rows() {
    return this.args.templates.map((template) => ({
      template,
      missingProperty:
        template.missing_properties[0] &&
        propertyName(template.missing_properties[0]),
      source: this.args.sources.find((item) => item.id === template.source_id),
      groups: this.args.groups.filter((group) =>
        template.group_ids.includes(group.id)
      ),
    }));
  }

  @action
  confirmDelete(template) {
    this.dialog.deleteConfirm({
      title: i18n("salesforce.card_templates.delete"),
      message: template.segment_count
        ? i18n("salesforce.card_templates.delete_message_in_use", {
            name: escapeExpression(template.name),
            count: template.segment_count,
          })
        : i18n("salesforce.card_templates.delete_message", {
            name: escapeExpression(template.name),
          }),
      confirmButtonLabel: "salesforce.card_templates.delete",
      didConfirm: () => this.#delete(template),
    });
  }

  async #delete(template) {
    try {
      await deleteCardTemplate(template.id);
      this.router.refresh(TEMPLATES_ROUTE);
      this.a11y.announce(i18n("salesforce.card_templates.deleted"));
    } catch (error) {
      popupAjaxError(error);
    }
  }

  <template>
    <div class="crm-card-templates admin-config-page__main-area" ...attributes>
      <DPageSubheader @titleLabel={{i18n "salesforce.card_templates.title"}}>
        <:actions as |actions|>
          {{#if @sources.length}}
            <actions.Primary
              data-test-new-template
              @label="salesforce.card_templates.new"
              @route={{NEW_ROUTE}}
            />
          {{/if}}
        </:actions>
      </DPageSubheader>

      {{#if this.rows.length}}
        <table class="d-table">
          <thead class="d-table__header">
            <tr>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.card_templates.template_name"
                }}</th>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.card_templates.data_source"
                }}</th>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.card_templates.visible_to"
                }}</th>
              <th class="d-table__header-cell">{{i18n
                  "salesforce.card_templates.last_updated"
                }}</th>
              <th class="d-table__header-cell"></th>
            </tr>
          </thead>
          <tbody class="d-table__body">
            {{#each this.rows key="template.id" as |row|}}
              <tr class="d-table__row" data-test-template={{row.template.id}}>
                <td class="d-table__cell --overview">
                  <div
                    class="d-table__overview-name"
                  >{{row.template.name}}</div>
                  {{#if row.missingProperty}}
                    <div
                      class="d-table__overview-about crm-card-templates__warning"
                      data-test-template-warning
                    >
                      {{dIcon "triangle-exclamation"}}
                      <span>{{i18n
                          "salesforce.card_templates.property_not_pulled"
                          property=row.missingProperty
                        }}</span>
                    </div>
                  {{/if}}
                </td>
                <td class="d-table__cell --detail">
                  <div class="d-table__mobile-label">{{i18n
                      "salesforce.card_templates.data_source"
                    }}</div>
                  <span>{{row.source.name}}</span>
                </td>
                <td class="d-table__cell --detail">
                  <div class="d-table__mobile-label">{{i18n
                      "salesforce.card_templates.visible_to"
                    }}</div>
                  <div class="crm-card-templates__groups">
                    {{#each row.groups key="id" as |group|}}
                      <DPill @label={{group.name}} />
                    {{/each}}
                  </div>
                </td>
                <td class="d-table__cell --detail">
                  <div class="d-table__mobile-label">{{i18n
                      "salesforce.card_templates.last_updated"
                    }}</div>
                  {{dFormatDate row.template.updated_at leaveAgo="true"}}
                </td>
                <td class="d-table__cell --controls">
                  <div class="d-table__cell-actions">
                    <DButton
                      class="btn-default btn-small"
                      data-test-edit-template={{row.template.id}}
                      @icon="pencil"
                      @route={{EDIT_ROUTE}}
                      @routeModels={{row.template.id}}
                      @title="salesforce.card_templates.edit"
                    />
                    <DButton
                      class="btn-danger btn-small"
                      data-test-delete-template={{row.template.id}}
                      @action={{fn this.confirmDelete row.template}}
                      @icon="trash-can"
                      @title="salesforce.card_templates.delete"
                    />
                  </div>
                </td>
              </tr>
            {{/each}}
          </tbody>
        </table>
      {{else if @sources.length}}
        <div>{{i18n "salesforce.card_templates.empty"}}</div>
      {{else}}
        <div>
          {{i18n "salesforce.card_templates.no_sources"}}
          <LinkTo
            data-test-open-configurations
            @route={{CONFIGURATIONS_ROUTE}}
          >{{i18n "salesforce.card_templates.open_configurations"}}</LinkTo>
        </div>
      {{/if}}
    </div>
  </template>
}
