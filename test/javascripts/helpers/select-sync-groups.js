import { click, find } from "@ember/test-helpers";
import selectKit from "discourse/tests/helpers/select-kit-helper";

const CHOOSER = '[data-name="group_ids"] .group-chooser';

export default async function selectSyncGroups(...names) {
  const chooser = selectKit(CHOOSER);
  await chooser.expand();
  while (find(`${CHOOSER} .selected-content .selected-choice`)) {
    await click(`${CHOOSER} .selected-content .selected-choice`);
  }
  for (const name of names) {
    await chooser.emptyFilter();
    await chooser.fillInFilter(name);
    await chooser.selectRowByName(name);
  }
  await chooser.collapse();
}
