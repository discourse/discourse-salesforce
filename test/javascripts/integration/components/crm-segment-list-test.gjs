import { render } from "@ember/test-helpers";
import { module, test } from "qunit";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import CrmSegmentList from "discourse/plugins/discourse-salesforce/discourse/components/crm-segment-list";

const row = (id) => `[data-test-segment="${id}"]`;

module("Integration | Component | CrmSegmentList", function (hooks) {
  setupRenderingTest(hooks);

  hooks.beforeEach(function () {
    this.owner.setupRouter();
    this.pulls = [{ id: 1, name: "Pull contacts", provider: "hubspot" }];
    this.configurations = [
      { id: 1, name: "Pull contacts", provider: "hubspot" },
    ];
    this.segment = {
      configuration_id: 1,
      configuration_name: "Pull contacts",
      conditions: {
        all: [
          { id: 1, object: "contact", property: "jobtitle", operator: "set" },
        ],
      },
      missing_properties: [],
    };
  });

  test("lists each segment with when it last synced", async function (assert) {
    this.segments = [
      { ...this.segment, id: "new", name: "Trial accounts" },
      {
        ...this.segment,
        id: "evaluated",
        name: "Decision makers",
        last_evaluated_at: new Date(
          Date.now() - 2 * 60 * 60 * 1000
        ).toISOString(),
      },
      {
        ...this.segment,
        id: "stale",
        name: "Former leads",
        connection_changed: true,
      },
    ];
    await render(
      <template>
        <CrmSegmentList
          @configurations={{this.configurations}}
          @segmentConfigurations={{this.pulls}}
          @segments={{this.segments}}
        />
      </template>
    );
    assert
      .dom(row("new"))
      .includesText("Trial accounts", "names the segment without a prefix");
    assert
      .dom(`${row("new")} [data-test-sync-status]`)
      .hasText("Not synced yet", "says when a segment has never run");
    assert
      .dom(`${row("evaluated")} [data-test-sync-status]`)
      .hasText("Synced 2h", "says when a segment last ran");
    assert
      .dom(`${row("stale")} [data-test-sync-status]`)
      .hasText("Connection changed", "flags a changed CRM connection");
    assert
      .dom(`${row("stale")} [data-test-row-error]`)
      .hasText("Save its pull again to resume syncing.", "says how to fix it");
    assert
      .dom("[data-test-define-segment]")
      .isNotDisabled("offers to define another segment");
  });

  test("shows CRM logos only when segments can belong to different CRMs", async function (assert) {
    this.segments = [{ ...this.segment, id: "hubspot", name: "Customers" }];
    this.hubspotOnly = [{ name: "hubspot", credentials_configured: true }];
    this.bothProviders = [
      ...this.hubspotOnly,
      { name: "salesforce", credentials_configured: true },
    ];
    await render(
      <template>
        <CrmSegmentList
          @configurations={{this.configurations}}
          @providers={{this.hubspotOnly}}
          @segmentConfigurations={{this.pulls}}
          @segments={{this.segments}}
        />
      </template>
    );
    assert
      .dom(`${row("hubspot")} .d-icon-fab-hubspot`)
      .doesNotExist("hides the logo when the only CRM owns every segment");

    await render(
      <template>
        <CrmSegmentList
          @configurations={{this.configurations}}
          @providers={{this.bothProviders}}
          @segmentConfigurations={{this.pulls}}
          @segments={{this.segments}}
        />
      </template>
    );
    assert
      .dom(`${row("hubspot")} .d-icon-fab-hubspot`)
      .exists("shows the logo when a second CRM is set up");
  });

  test("names a segment's missing property", async function (assert) {
    this.segments = [
      {
        ...this.segment,
        id: "condition",
        name: "Decision makers",
        missing_properties: ["contact.jobtitle"],
      },
      {
        ...this.segment,
        id: "flair",
        name: "Enterprise customers",
        missing_properties: ["contact.plan"],
      },
    ];
    await render(
      <template>
        <CrmSegmentList
          @configurations={{this.configurations}}
          @segmentConfigurations={{this.pulls}}
          @segments={{this.segments}}
        />
      </template>
    );
    assert
      .dom(`${row("condition")} [data-test-row-error]`)
      .hasText("jobtitle is no longer pulled.");
    assert
      .dom(`${row("flair")} [data-test-row-error]`)
      .hasText("plan is no longer pulled.");
  });

  test("sends the admin to data sync when no pull exists", async function (assert) {
    this.noPulls = [];
    await render(
      <template>
        <CrmSegmentList @segmentConfigurations={{this.noPulls}} />
      </template>
    );
    assert
      .dom("[data-test-segments-need-pull]")
      .includesText("Set up a pull first.", "explains what is missing");
    assert
      .dom("[data-test-segments-need-pull] .btn")
      .hasText("Open data sync", "offers the way to the pulls");
    assert
      .dom("[data-test-define-segment]")
      .doesNotExist("does not offer a segment that cannot be defined");
  });

  test("offers the first segment once a pull exists", async function (assert) {
    await render(
      <template>
        <CrmSegmentList @segmentConfigurations={{this.pulls}} />
      </template>
    );
    assert
      .dom("[data-test-no-segments]")
      .includesText("No segments yet.", "says the list is empty");
    assert
      .dom("[data-test-no-segments] .btn")
      .hasText("New segment", "offers to define one");
  });
});
