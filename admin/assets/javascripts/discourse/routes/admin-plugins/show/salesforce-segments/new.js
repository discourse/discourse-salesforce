import { createSegment } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";
import { SegmentEditorRoute } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceSegmentsNewRoute extends SegmentEditorRoute {
  recordFor({ segmentConfigurations }) {
    return segmentConfigurations?.length
      ? createSegment(segmentConfigurations[0].id)
      : null;
  }
}
