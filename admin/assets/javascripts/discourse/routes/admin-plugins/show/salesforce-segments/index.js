import DiscourseRoute from "discourse/routes/discourse";
import { loadSegments } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";

export default class SalesforceSegmentsIndexRoute extends DiscourseRoute {
  model() {
    return loadSegments();
  }
}
