import DiscourseRoute from "discourse/routes/discourse";
import { loadCardTemplates } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

export default class CrmCardTemplatesIndexRoute extends DiscourseRoute {
  model() {
    return loadCardTemplates();
  }
}
