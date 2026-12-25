import Component from "@glimmer/component";
import { array } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import BackButton from "discourse/components/back-button";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { i18n } from "discourse-i18n";
import CrmSegmentEditor from "discourse/plugins/discourse-salesforce/discourse/components/crm-segment-editor";
import {
  saveSegment,
  segmentPayload,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import { CONFIGURATIONS_ROUTE } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class CrmSegmentPage extends Component {
  @service router;
  @service toasts;

  @action
  close() {
    return this.router.transitionTo(CONFIGURATIONS_ROUTE);
  }

  @action
  async save(form) {
    try {
      await saveSegment(this.args.model.record.id, segmentPayload(form));
      this.toasts.success({
        duration: "short",
        data: { message: i18n("salesforce.guided_sync.segments.saved") },
      });
      return true;
    } catch (error) {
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
          {{i18n "salesforce.guided_sync.segments.errors.connection_changed"}}
        </div>
      {{/if}}
      <CrmSegmentEditor
        @configurations={{model.segmentConfigurations}}
        @groups={{model.segmentGroups}}
        @properties={{model.segmentProperties}}
        @record={{model.record}}
        @onClose={{this.close}}
        @onSave={{this.save}}
      />
    {{/each}}
  </template>
}
