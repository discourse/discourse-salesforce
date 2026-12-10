import { click, render } from "@ember/test-helpers";
import { module, test } from "qunit";
import DialogHolder from "discourse/dialog-holder/components/dialog-holder";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender from "discourse/tests/helpers/create-pretender";
import CrmSyncConfigurations from "discourse/plugins/discourse-salesforce/discourse/components/crm-sync-configurations";
import {
  createPullConfiguration,
  createSyncConfiguration,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const NEW_MENU = ".salesforce-sync-configurations__new";
const newOption = (id) => `[data-test-new-option="${id}"]`;

module("Integration | Component | CrmSyncConfigurations", function (hooks) {
  setupRenderingTest(hooks);
  hooks.beforeEach(function () {
    this.targets = [
      { provider: "salesforce", object: "Lead" },
      { provider: "salesforce", object: "Contact" },
    ];
    this.pullTargets = [
      { provider: "hubspot", object: "contact" },
      { provider: "salesforce", object: "Lead" },
      { provider: "salesforce", object: "Contact" },
    ];
    this.providers = [{ name: "salesforce", credentials_configured: true }];
    this.allProviders = [
      { name: "salesforce", credentials_configured: true },
      { name: "hubspot", credentials_configured: true },
    ];
  });

  test("renders unknown targets without inline sync errors", async function (assert) {
    this.records = [
      {
        id: "custom",
        name: "Custom object",
        provider: "salesforce",
        object: "Custom__c",
        direction: "outbound",
        kind: "users",
        groups: [],
      },
      {
        id: "unknown",
        name: "Unknown provider",
        provider: "other-crm",
        object: "Person",
        direction: "outbound",
        kind: "users",
        groups: [],
      },
      {
        id: "quota",
        name: "HubSpot export",
        provider: "hubspot",
        object: "contact",
        direction: "outbound",
        kind: "users",
        groups: [],
        sync_status: { error: "Hubspot::DailyQuotaExceeded" },
      },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @records={{this.records}}
          @providers={{this.allProviders}}
          @targets={{this.targets}}
        />
      </template>
    );
    assert
      .dom('[data-test-configuration="custom"]')
      .includesText("Salesforce - Custom__c");
    assert
      .dom('[data-test-configuration="unknown"]')
      .includesText("other-crm - Person");
    assert
      .dom(
        '[data-test-configuration="quota"] .salesforce-sync-configurations__status'
      )
      .doesNotExist();
  });

  test("offers each kind of configuration before anything is set up", async function (assert) {
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @pullTargets={{this.pullTargets}}
          @providers={{this.allProviders}}
        />
      </template>
    );
    assert
      .dom("[data-test-sync-users]")
      .hasText("Send users to CRM", "offers to send users");
    assert.dom("[data-test-pull-crm]").isEnabled("offers to pull from the CRM");
    assert
      .dom("[data-test-sync-posts]")
      .isDisabled("post syncing is not available");
  });

  test("lists saved configurations and the kinds that can be added", async function (assert) {
    this.records = [
      {
        ...createSyncConfiguration(),
        id: "lead",
        name: "Lead sync",
        groups: ["partners"],
        group_ids: [3],
      },
      {
        ...createSyncConfiguration(),
        id: "contact",
        name: "Contact sync",
        object: "Contact",
        groups: ["customers"],
        group_ids: [2],
        schedule: "weekly",
      },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @providers={{this.providers}}
          @records={{this.records}}
        />
      </template>
    );
    assert
      .dom('[data-test-configuration="lead"]')
      .includesText("Send users to CRM");
    await click(NEW_MENU);
    assert.dom(newOption("posts")).isDisabled("post syncing is not available");
    assert
      .dom(newOption("posts"))
      .includesText("Coming soon", "explains its availability");
  });

  test("requires configured plugin credentials before opening setup", async function (assert) {
    this.noCredentials = [
      { name: "salesforce", credentials_configured: false },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @providers={{this.noCredentials}}
        />
      </template>
    );
    assert
      .dom("[data-test-credentials-required]")
      .exists("explains the missing credentials");
    assert
      .dom("[data-test-sync-users]")
      .doesNotExist("hides setup until credentials are configured");
    assert
      .dom('a[href="/admin/plugins/discourse-salesforce/settings"]')
      .exists("links to plugin settings");
  });

  test("confirms configuration deletion and preserves the list when cancelled", async function (assert) {
    let requests = 0;
    pretender.delete(
      "/salesforce/admin/guided-sync/configurations/lead.json",
      () => {
        requests++;
        return [204, {}, ""];
      }
    );
    this.records = [
      {
        ...createSyncConfiguration(),
        id: "lead",
        name: "<b>Lead sync</b>",
        active: true,
      },
      {
        ...createSyncConfiguration(),
        id: "contact",
        object: "Contact",
        name: "Contact sync",
        active: true,
        sync_status: { error: "Salesforce::InvalidApiResponse" },
      },
      {
        ...createSyncConfiguration(),
        id: "stale-connection",
        name: "Previous Salesforce account",
        connection_changed: true,
      },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @providers={{this.providers}}
          @records={{this.records}}
        /><DialogHolder />
      </template>
    );
    assert
      .dom(
        '[data-test-configuration="lead"] .salesforce-sync-configurations__status'
      )
      .doesNotExist("successful configurations do not need a status label");
    assert
      .dom(
        '[data-test-configuration="contact"] .salesforce-sync-configurations__status'
      )
      .doesNotExist();
    assert
      .dom(
        '[data-test-configuration="stale-connection"] .salesforce-sync-configurations__status'
      )
      .hasText(
        "CRM connection changed. Configure and save again to resume syncing."
      );
    await click('[data-test-delete-configuration="lead"]');
    assert
      .dom(".dialog-body")
      .includesText(
        "<b>Lead sync</b>",
        "names the configuration using escaped text"
      );
    assert
      .dom(".dialog-body b")
      .doesNotExist("treats configuration names as text");
    await click(".dialog-footer .btn-default");
    assert.strictEqual(requests, 0, "cancelling sends no deletion request");
    assert
      .dom('[data-test-configuration="lead"]')
      .exists("keeps the configuration after cancellation");
    await click('[data-test-delete-configuration="lead"]');
    await click(".dialog-footer .btn-danger");
    assert.strictEqual(requests, 1, "deletes only after confirmation");
    assert
      .dom('[data-test-configuration="lead"]')
      .doesNotExist("removes the deleted configuration from the list");
    assert
      .dom('[data-test-configuration="contact"]')
      .exists("keeps the other configuration");
  });

  test("offers a pull for each CRM object until every one is configured", async function (assert) {
    this.records = [];
    this.noPullTargets = [];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @pullTargets={{this.noPullTargets}}
          @providers={{this.providers}}
          @records={{this.records}}
        />
      </template>
    );
    assert
      .dom("[data-test-pull-crm]")
      .isDisabled("cannot pull without a CRM that offers pulls");

    this.records = [
      {
        ...createPullConfiguration({ provider: "hubspot", object: "contact" }),
        id: "hubspot",
        name: "Pull HubSpot contacts",
      },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @pullTargets={{this.pullTargets}}
          @providers={{this.allProviders}}
          @records={{this.records}}
        />
        <DialogHolder />
      </template>
    );
    assert
      .dom("[data-test-pull-crm]")
      .doesNotExist("shows the landing cards only before anything is set up");
    await click(NEW_MENU);
    assert
      .dom(newOption("pull"))
      .isNotDisabled("offers the objects not pulled yet");
    assert
      .dom('[data-test-configuration="hubspot"]')
      .includesText("Pull users from CRM", "labels the type");
    assert
      .dom('[data-test-configuration="hubspot"]')
      .includesText("HubSpot - Contacts", "labels the CRM object");
    assert
      .dom(
        '[data-test-configuration="hubspot"] [data-test-configuration-scope]'
      )
      .includesText("All users", "pulls apply to every user");
    this.records = this.pullTargets.map((target) => ({
      ...createPullConfiguration(target),
      id: `${target.provider}-${target.object}`,
      name: "Pull",
    }));
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @pullTargets={{this.pullTargets}}
          @providers={{this.allProviders}}
          @records={{this.records}}
        />
      </template>
    );
    await click(NEW_MENU);
    assert.dom(newOption("pull")).isDisabled("allows one pull per CRM object");
    assert.dom(newOption("pull")).hasAttribute("title", "Already configured");
  });

  test("lists a HubSpot push alongside an existing pull", async function (assert) {
    this.targets = [{ provider: "hubspot", object: "contact" }];
    this.providers = [{ name: "hubspot", credentials_configured: true }];
    this.pullTargets = [{ provider: "hubspot", object: "contact" }];
    this.records = [
      {
        ...createPullConfiguration(this.pullTargets[0]),
        id: "pull",
        name: "Pull contacts",
      },
      {
        ...createSyncConfiguration(this.targets[0]),
        id: "push",
        name: "Send members",
        sync_status: { error: "Hubspot::MissingContact" },
      },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @pullTargets={{this.pullTargets}}
          @providers={{this.providers}}
          @records={{this.records}}
        />
      </template>
    );
    await click(NEW_MENU);
    assert.dom(newOption("users")).isNotDisabled();
    assert.dom(newOption("pull")).isDisabled();
    await click(NEW_MENU);
    assert
      .dom('[data-test-configuration="push"]')
      .doesNotIncludeText("Restore it or create a replacement");
    assert
      .dom('[data-test-configuration="push"]')
      .includesText("Send users to CRM");
    assert
      .dom('[data-test-configuration="push"]')
      .doesNotIncludeText("Salesforce");
  });
});
