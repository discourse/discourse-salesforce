import CrmSyncConfigurations from "discourse/plugins/discourse-salesforce/discourse/components/crm-sync-configurations";

export default <template>
  <CrmSyncConfigurations
    @segmentConfigurations={{@model.segmentConfigurations}}
    @segmentProperties={{@model.segmentProperties}}
    @segments={{@model.segments}}
    @targets={{@model.targets}}
    @pullTargets={{@model.pull_targets}}
    @providers={{@model.providers}}
    @records={{@model.configurations}}
  />
</template>
