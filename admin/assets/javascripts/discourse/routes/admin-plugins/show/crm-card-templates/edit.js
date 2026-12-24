import { service } from "@ember/service";
import DiscourseRoute from "discourse/routes/discourse";
import {
  loadCardTemplates,
  TEMPLATES_ROUTE,
  withLoadedSource,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";

export default class CrmCardTemplatesEditRoute extends DiscourseRoute {
  @service router;

  async model({ id }) {
    const data = await loadCardTemplates();
    const template = data.templates.find((item) => String(item.id) === id);
    if (!template) {
      this.router.replaceWith(TEMPLATES_ROUTE);
      return;
    }
    return withLoadedSource({ ...data, template });
  }
}
