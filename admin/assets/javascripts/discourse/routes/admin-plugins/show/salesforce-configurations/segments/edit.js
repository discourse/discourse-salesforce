import { segmentForm } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import { ConfigurationEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceConfigurationsSegmentsEditRoute extends ConfigurationEditorRoute {
  recordFor({ segments }, { id }) {
    const segment = segments?.find((item) => String(item.id) === id);
    return segment ? segmentForm(segment) : null;
  }
}
