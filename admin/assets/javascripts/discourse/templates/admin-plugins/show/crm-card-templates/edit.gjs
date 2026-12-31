import CrmCardTemplateEditor from "discourse/plugins/discourse-salesforce/discourse/components/crm-card-template-editor";

export default <template>
  <CrmCardTemplateEditor
    @groups={{@model.groups}}
    @template={{@model.template}}
    @sources={{@model.sources}}
  />
</template>
