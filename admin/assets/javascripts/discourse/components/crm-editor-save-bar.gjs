import Component from "@glimmer/component";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DFloatingControlBar from "discourse/ui-kit/d-floating-control-bar";
import { i18n } from "discourse-i18n";

const PREFIX = "salesforce.guided_sync";

export default class CrmEditorSaveBar extends Component {
  @service dialog;

  @action
  confirmDiscard() {
    this.dialog.confirm({
      title: i18n(`${PREFIX}.cancel_title`),
      message: i18n(`${PREFIX}.cancel_message`),
      confirmButtonLabel: `${PREFIX}.discard_changes`,
      confirmButtonClass: "btn-danger",
      cancelButtonLabel: `${PREFIX}.keep_editing`,
      didConfirm: this.args.onDiscard,
    });
  }

  @action
  submitFromKeyboard(event) {
    event.preventDefault();
    event.currentTarget.form.elements.namedItem("crm-editor-save").click();
  }

  <template>
    {{#if @onDiscard}}
      {{! Implicit submission must use the floating bar’s pending state too. }}
      <input type="submit" hidden {{on "click" this.submitFromKeyboard}} />
      <DFloatingControlBar
        @label={{@title}}
        @saveLabel={{i18n @submitLabel}}
        @discardLabel={{i18n "salesforce.guided_sync.discard_changes"}}
        @onSave={{@onSubmit}}
        @onDiscard={{this.confirmDiscard}}
        @saveButtonId="crm-editor-save"
      />
    {{else}}
      <@submitButton id="crm-editor-save" @label={{@submitLabel}} />
    {{/if}}
  </template>
}
