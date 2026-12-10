import { createSegment } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import { ConfigurationEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceConfigurationsSegmentsNewRoute extends ConfigurationEditorRoute {
  recordFor({ segmentConfigurations }) {
    return segmentConfigurations?.length
      ? createSegment(segmentConfigurations[0].id)
      : null;
  }
}
