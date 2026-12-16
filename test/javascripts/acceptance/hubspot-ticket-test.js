import { click, visit } from "@ember/test-helpers";
import { test } from "qunit";
import { cloneJSON } from "discourse/lib/object";
import topicFixtures from "discourse/tests/fixtures/topic";
import {
  acceptance,
  publishToMessageBus,
} from "discourse/tests/helpers/qunit-helpers";

const ticket = {
  id: "55",
  url: "https://app.hubspot.com/contacts/12345/record/0-5/55",
  stage_id: "3",
  stages: [
    { id: "1", label: "New" },
    { id: "3", label: "Waiting on us" },
    { id: "4", label: "Closed" },
  ],
};

acceptance("HubSpot ticket on a topic", function (needs) {
  needs.user({ admin: true });
  needs.settings({ hubspot_enabled: true, salesforce_enabled: false });
  needs.pretender((server, helper) => {
    server.get("/t/280.json", () => {
      const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
      topic.hubspot_ticket = ticket;
      return helper.response(topic);
    });
    server.get("/t/280", () => {
      const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
      topic.hubspot_ticket = null;
      return helper.response(topic);
    });
    server.post("/salesforce/hubspot/tickets/sync", () =>
      helper.response({ ticket: { ...ticket, stage_id: "4" } })
    );
  });

  test("clears the card when another admin unlinks the ticket", async function (assert) {
    await visit("/t/internationalization-localization/280");
    assert.dom(".hubspot-ticket").exists();
    await publishToMessageBus("/topic/280", { reload_topic: true });
    assert.dom(".hubspot-ticket").doesNotExist();
    await click(".toggle-admin-menu");
    assert.dom(".topic-admin-hubspot-ticket").doesNotExist();
  });

  test("shows the pipeline once and updates the current stage from the wrench menu", async function (assert) {
    await visit("/t/internationalization-localization/280");
    assert.dom(".hubspot-ticket").exists({ count: 1 });
    assert.dom("#post_1 .hubspot-ticket__title").hasText("HubSpot ticket #55");
    assert.dom(".hubspot-ticket__link").hasAttribute("href", ticket.url);
    assert.dom(".hubspot-ticket__stage.is-reached").exists({ count: 2 });
    assert
      .dom('.hubspot-ticket [aria-current="step"]')
      .hasText("Waiting on us");
    await click(".toggle-admin-menu");
    assert.dom(".unlink-hubspot-ticket").doesNotExist();
    await click(".topic-admin-hubspot-ticket");
    assert.dom('.hubspot-ticket [aria-current="step"]').hasText("Closed");
  });
});

acceptance("HubSpot menu without a ticket", function (needs) {
  needs.user({ admin: true });
  needs.settings({ hubspot_enabled: true });

  test("does not offer manual creation", async function (assert) {
    await visit("/t/internationalization-localization/280");
    await click(".toggle-admin-menu");
    assert.dom(".topic-admin-hubspot-ticket").doesNotExist();
    assert.dom(".hubspot-ticket").doesNotExist();
  });
});

acceptance("Missing HubSpot ticket", function (needs) {
  needs.user({ admin: true });
  needs.settings({ hubspot_enabled: true });
  let unlinked;
  needs.pretender((server, helper) => {
    server.get("/t/280.json", () => {
      const topic = cloneJSON(topicFixtures["/t/280/1.json"]);
      topic.hubspot_ticket = ticket;
      return helper.response(topic);
    });
    server.post("/salesforce/hubspot/tickets/sync", () =>
      helper.response({
        ticket: { id: "55", account: "12345", url: ticket.url, missing: true },
      })
    );
    server.delete("/salesforce/hubspot/tickets/55", () => {
      unlinked = true;
      return helper.response(204);
    });
  });

  test("warns before removing the missing ticket and lets the admin cancel", async function (assert) {
    unlinked = false;
    await visit("/t/internationalization-localization/280");
    await click(".toggle-admin-menu");
    await click(".topic-admin-hubspot-ticket");
    assert.dom(".hubspot-ticket").includesText("Reply sync is paused");
    assert.dom(".hubspot-ticket__stages").doesNotExist();
    await click(".toggle-admin-menu");
    await click(".unlink-hubspot-ticket");
    assert.dom("#dialog-holder").includesText("#55");
    assert.dom("#dialog-holder").includesText("send previous replies again");
    await click("#dialog-holder .btn-default");
    assert.false(unlinked);
    assert.dom(".hubspot-ticket").exists();
    await click(".toggle-admin-menu");
    await click(".unlink-hubspot-ticket");
    await click("#dialog-holder .btn-primary");
    assert.true(unlinked);
    assert.dom(".hubspot-ticket").doesNotExist();
  });
});
