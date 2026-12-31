import CrmSegmentList from "discourse/plugins/discourse-salesforce/discourse/components/crm-segment-list";

export default <template>
  <CrmSegmentList
    @configurations={{@model.configurations}}
    @segmentConfigurations={{@model.segmentConfigurations}}
    @segmentProperties={{@model.segmentProperties}}
    @segments={{@model.segments}}
  />
</template>
