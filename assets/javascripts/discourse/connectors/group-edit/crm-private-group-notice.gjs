import DFlashMessage from "discourse/ui-kit/d-flash-message";
import { i18n } from "discourse-i18n";

export default <template>
  {{#if @outletArgs.group.crmPrivateDefault}}
    <DFlashMessage
      class="crm-private-group-notice"
      data-test-crm-private-group-notice
      @flash={{i18n "salesforce.guided_sync.private_group_notice"}}
      @type="info"
    />
  {{/if}}
</template>
