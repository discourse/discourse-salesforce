import { service } from "@ember/service";
import DiscourseRoute from "discourse/routes/discourse";
import {
  createCardTemplate,
  loadCardTemplates,
  TEMPLATES_ROUTE,
  withLoadedSource,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

export default class CrmCardTemplatesNewRoute extends DiscourseRoute {
  @service router;

  async model() {
    const data = await loadCardTemplates();
    if (!data.sources.length) {
      this.router.replaceWith(TEMPLATES_ROUTE);
      return;
    }
    return withLoadedSource({
      ...data,
      template: createCardTemplate(data.sources[0].id),
    });
  }
}
