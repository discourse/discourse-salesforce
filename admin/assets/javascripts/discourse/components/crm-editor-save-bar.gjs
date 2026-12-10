import Component from "@glimmer/component";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { or } from "discourse/truth-helpers";
import DFloatingControlBar from "discourse/ui-kit/d-floating-control-bar";
import { i18n } from "discourse-i18n";

export default class CrmEditorSaveBar extends Component {
  @service dialog;

  get discardLabel() {
    return this.args.isNew
      ? i18n("cancel")
      : i18n("salesforce.guided_sync.discard_changes");
  }

  @action
  discard() {
    if (!this.args.isDirty) {
      this.args.onDiscard();
      return;
    }
    this.dialog.confirm({
      ...(this.args.isNew
        ? {
            title: i18n("salesforce.guided_sync.cancel_new_title"),
            message: i18n("salesforce.guided_sync.cancel_new_message"),
            confirmButtonLabel: "salesforce.guided_sync.discard_new",
          }
        : {
            title: i18n("salesforce.guided_sync.cancel_title"),
            message: i18n("salesforce.guided_sync.cancel_message"),
            confirmButtonLabel: "salesforce.guided_sync.discard_changes",
          }),
      confirmButtonClass: "btn-danger",
      cancelButtonLabel: "salesforce.guided_sync.keep_editing",
      didConfirm: this.args.onDiscard,
    });
  }

  @action
  submitFromKeyboard(event) {
    event.preventDefault();
    event.currentTarget.form.elements.namedItem("crm-editor-save")?.click();
  }

  <template>
    {{#if @onDiscard}}
      {{! Implicit submission must use the floating bar’s pending state too. }}
      <input type="submit" hidden {{on "click" this.submitFromKeyboard}} />
      {{#if (or @isNew @isDirty)}}
        <DFloatingControlBar
          @label={{@title}}
          @saveLabel={{i18n @submitLabel}}
          @discardLabel={{this.discardLabel}}
          @onSave={{@onSubmit}}
          @onDiscard={{this.discard}}
          @saveButtonId="crm-editor-save"
        />
      {{/if}}
    {{else}}
      <@submitButton id="crm-editor-save" @label={{@submitLabel}} />
    {{/if}}
  </template>
}
