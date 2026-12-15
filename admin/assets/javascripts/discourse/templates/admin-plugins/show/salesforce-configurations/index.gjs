import CrmSyncConfigurations from "discourse/plugins/discourse-salesforce/discourse/components/crm-sync-configurations";

export default <template>
  <CrmSyncConfigurations
    @segmentConfigurations={{@model.segmentConfigurations}}
    @segmentProperties={{@model.segmentProperties}}
    @segments={{@model.segments}}
    @topicTargets={{@model.topic_targets}}
    @targets={{@model.targets}}
    @pullTargets={{@model.pull_targets}}
    @providers={{@model.providers}}
    @records={{@model.configurations}}
  />
</template>
