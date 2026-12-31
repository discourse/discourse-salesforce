import CrmSyncConfigurations from "discourse/plugins/discourse-salesforce/discourse/components/crm-sync-configurations";

export default <template>
  <CrmSyncConfigurations
    @topicTargets={{@model.topic_targets}}
    @targets={{@model.targets}}
    @pullTargets={{@model.pull_targets}}
    @providers={{@model.providers}}
    @records={{@model.configurations}}
  />
</template>
