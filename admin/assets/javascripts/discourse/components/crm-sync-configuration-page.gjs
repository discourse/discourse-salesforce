import Component from "@glimmer/component";
import { array } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import BackButton from "discourse/components/back-button";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";
import CrmInboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-inbound-sync-configuration";
import CrmOutboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-outbound-sync-configuration";
import CrmTopicSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-topic-sync-configuration";
import {
  CONFIGURATIONS_ROUTE,
  pullTargetsWithStatus,
} from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import { mappingSaveError } from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

export default class CrmSyncConfigurationPage extends Component {
  @service router;
  @service toasts;

  get inbound() {
    return this.args.model.record.direction === "inbound";
  }

  get editor() {
    if (this.args.model.record.kind === "topics") {
      return CrmTopicSyncConfiguration;
    }
    return this.inbound
      ? CrmInboundSyncConfiguration
      : CrmOutboundSyncConfiguration;
  }

  get targets() {
    if (this.args.model.record.kind === "topics") {
      return this.args.model.topic_targets;
    }
    const { configurations, pull_targets, targets } = this.args.model;
    return this.inbound
      ? pullTargetsWithStatus(pull_targets, configurations)
      : targets;
  }

  @action
  close() {
    return this.router.transitionTo(CONFIGURATIONS_ROUTE);
  }

  @action
  async save(configuration) {
    try {
      const id = this.args.model.record.id;
      await ajax(
        `/salesforce/admin/guided-sync/configurations${id ? `/${id}` : ""}.json`,
        {
          type: id ? "PUT" : "POST",
          contentType: "application/json",
          data: JSON.stringify({ configuration }),
        }
      );
      this.toasts.success({
        duration: "short",
        data: { message: i18n("salesforce.guided_sync.save_success") },
      });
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

  <template>
    <BackButton
      @label="salesforce.guided_sync.back"
      @route={{CONFIGURATIONS_ROUTE}}
    />
    {{#each (array @model) as |model|}}
      {{#if model.record.connection_changed}}
        <div
          class="alert alert-error crm-connection-notice"
          data-test-connection-changed
        >
          {{i18n "salesforce.guided_sync.connection_changed"}}
        </div>
      {{/if}}
      <this.editor
        @groups={{model.groups}}
        @record={{model.record}}
        @targets={{this.targets}}
        @onClose={{this.close}}
        @onSave={{this.save}}
      />
    {{/each}}
  </template>
}
