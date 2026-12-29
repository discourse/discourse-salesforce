import { getOwner } from "@ember/owner";
import { setupTest } from "ember-qunit";
import { module, test } from "qunit";
import pretender, { response } from "discourse/tests/helpers/create-pretender";

module("Unit | Service | crm-card-details", function (hooks) {
  setupTest(hooks);

  hooks.beforeEach(function () {
    this.service = getOwner(this).lookup("service:crm-card-details");
    this.requests = [];
    this.status = 200;
    pretender.get("/salesforce/posts/:post_id/crm-card.json", (request) => {
      this.requests.push(Number(request.params.post_id));
      return response(this.status, {
        sections: [{ title: `Post ${request.params.post_id}`, fields: [] }],
        synced_at: null,
      });
    });
  });

  test("loads an author's details once for a topic", async function (assert) {
    const first = this.service.load({ id: 10, topic_id: 1, user_id: 5 });
    const second = this.service.load({ id: 11, topic_id: 1, user_id: 5 });

    assert.strictEqual(
      (await second).sections[0].title,
      "Post 10",
      "the author's other post gets the first post's response"
    );
    await first;
    await this.service.load({ id: 10, topic_id: 1, user_id: 5 });
    assert.deepEqual(this.requests, [10], "only one request was sent");
  });

  test("loads each author's details separately", async function (assert) {
    await this.service.load({ id: 10, topic_id: 1, user_id: 5 });
    await this.service.load({ id: 12, topic_id: 1, user_id: 6 });

    assert.deepEqual(this.requests, [10, 12], "each author has a request");
  });

  test("loads an author's details again in another topic", async function (assert) {
    await this.service.load({ id: 10, topic_id: 1, user_id: 5 });
    await this.service.load({ id: 20, topic_id: 2, user_id: 5 });
    await this.service.load({ id: 10, topic_id: 1, user_id: 5 });

    assert.deepEqual(
      this.requests,
      [10, 20, 10],
      "leaving a topic drops what was loaded for it"
    );
  });

  test("retries after a failed request", async function (assert) {
    const post = { id: 10, topic_id: 1, user_id: 5 };
    this.status = 500;
    await assert.rejects(this.service.load(post), "the failure is passed on");

    this.status = 200;
    const details = await this.service.load(post);

    assert.strictEqual(details.sections[0].title, "Post 10", "it loads again");
    assert.deepEqual(this.requests, [10, 10], "the failure was not kept");
  });
});
