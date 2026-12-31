import CrmCardTemplates from "discourse/plugins/discourse-salesforce/discourse/components/crm-card-templates";

export default <template>
  <CrmCardTemplates
    @groups={{@model.groups}}
    @sources={{@model.sources}}
    @templates={{@model.templates}}
  />
</template>
