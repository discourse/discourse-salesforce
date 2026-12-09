import Component from "@glimmer/component";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import DMultiSelect from "discourse/ui-kit/d-multi-select";
import { i18n } from "discourse-i18n";

// Picks the Discourse groups a sync applies to.
// `@groups` is the list known up front, used when searching fails.
export default class CrmGroupSelect extends Component {
  @action
  async findGroups(query) {
    try {
      const result = await ajax("/salesforce/admin/guided-sync/groups.json", {
        data: { q: query || "" },
      });
      return result.groups;
    } catch {
      return (this.args.groups || []).filter((group) =>
        group.name.toLowerCase().includes((query || "").toLowerCase())
      );
    }
  }

  @action
  compareGroups(a, b) {
    return String(a.id) === String(b.id);
  }

  <template>
    <div class="salesforce-sync-configuration__group-controls">
      <DMultiSelect
        @compareFn={{this.compareGroups}}
        @label={{i18n "salesforce.guided_sync.group"}}
        @loadFn={{this.findGroups}}
        @matchTriggerWidth={{true}}
        @onChange={{@onChange}}
        @selection={{@selection}}
      >
        <:selection as |group|>{{group.name}}</:selection>
        <:result as |group|>{{group.name}}</:result>
      </DMultiSelect>
    </div>
  </template>
}
