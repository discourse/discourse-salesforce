import {
  click,
  fillIn,
  find,
  render,
  rerender,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import DialogHolder from "discourse/dialog-holder/components/dialog-holder";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender from "discourse/tests/helpers/create-pretender";
import formKit from "discourse/tests/helpers/form-kit-helper";
import selectKit from "discourse/tests/helpers/select-kit-helper";
import CrmSyncConfigurations from "discourse/plugins/discourse-salesforce/discourse/components/crm-sync-configurations";
import CrmTopicSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-topic-sync-configuration";
import {
  createPullConfiguration,
  createSyncConfiguration,
  createTopicConfiguration,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";

const NEW_MENU = ".salesforce-sync-configurations__new";
const newOption = (id) => `[data-test-new-option="${id}"]`;

module("Integration | Component | CrmSyncConfigurations", function (hooks) {
  setupRenderingTest(hooks);
  hooks.beforeEach(function () {
    pretender.get("/salesforce/admin/guided-sync/topic-access.json", () => [
      204,
      {},
      "",
    ]);
    this.topicTargets = [{ provider: "salesforce", object: "Case" }];
    this.record = createTopicConfiguration(this.topicTargets[0]);
    this.onClose = () => {};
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
      .exists("lists an object it does not know");
    assert
      .dom('[data-test-configuration="unknown"]')
      .exists("lists a provider it does not know");
    assert
      .dom('[data-test-configuration="quota"] [data-test-row-error]')
      .doesNotExist("sync errors are not shown inline");
  });

  test("previews and saves a category without requiring tags", async function (assert) {
    const category = this.site.categories[0];
    this.onSave = (data) => {
      assert.deepEqual(data.category_ids, [category.id]);
      assert.deepEqual(data.tag_names, []);
      assert.step("saved");
    };
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      (request) => {
        assert.deepEqual(JSON.parse(request.requestBody), {
          category_ids: [category.id],
          tag_ids: [],
          tag_names: [],
        });
        return [200, { "Content-Type": "application/json" }, '{"count":3}'];
      }
    );
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onSave={{this.onSave}}
          @onClose={{this.onClose}}
        />
      </template>
    );
    await click("#crm-editor-save");
    assert
      .dom(".form-kit__errors-summary")
      .includesText("Select at least one category or tag");
    assert
      .dom(".category-selector .select-kit-header")
      .hasAttribute("aria-label", "Topics in any of these categories");
    const chooser = selectKit(".category-selector");
    await chooser.expand();
    await chooser.selectRowByValue(category.id);
    assert
      .dom('[data-name="tags"] .form-kit__container-help-text')
      .hasText("3 existing topics match this selection");
    assert
      .dom('[data-name="backfill"] label')
      .hasText("Include existing topics");
    await click("#crm-editor-save");
    assert.verifySteps(["saved"]);
  });

  test("waits for access and topic count checks before saving a backfill choice", async function (assert) {
    this.record = {
      provider: "salesforce",
      object: "Case",
      tags: [{ id: 42, name: "support" }],
      schedule: "manual",
      backfill: true,
    };
    this.topicTargets = [this.record];
    this.onSave = ({ backfill, tag_ids }) => {
      assert.deepEqual(tag_ids, [42]);
      assert.false(backfill);
      assert.step("saved");
    };
    let countRequest;
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      (request) => {
        countRequest = request;
        return [200, { "Content-Type": "application/json" }, '{"count":0}'];
      },
      true
    );
    let pending;
    pretender.get(
      "/salesforce/admin/guided-sync/topic-access.json",
      (request) => {
        pending = request;
        return [204, {}, ""];
      },
      true
    );

    const rendering = render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onSave={{this.onSave}}
          @onClose={{this.onClose}}
        />
      </template>
    );
    await waitUntil(() => pending && countRequest && find("#crm-editor-save"));
    assert.dom('[data-name="schedule"] select').isEnabled();
    assert.dom(".crm-topic-sync-configuration .spinner").doesNotExist();
    find("#crm-editor-save").click();
    await waitUntil(
      () => find(".d-floating-control-bar .btn-default").disabled
    );
    assert.dom(".form-kit__errors-summary").doesNotExist();
    assert.verifySteps([]);
    pretender.resolve(pending);
    await rerender();
    assert.verifySteps([]);
    pretender.resolve(countRequest);
    await rendering;
    await waitUntil(
      () => !find(".d-floating-control-bar .btn-default").disabled
    );
    assert.dom(".crm-permission-status").doesNotExist();
    assert.verifySteps(["saved"]);
  });

  test("Lead conversion is opt-in, checks access, and clears when Contact creation is disabled", async function (assert) {
    this.record = {
      provider: "salesforce",
      object: "Case",
      tags: [{ id: 42, name: "support" }],
      schedule: "manual",
    };
    this.topicTargets = [this.record];
    let saved, checked;
    this.onSave = (data) => {
      saved = data;
    };
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      () => [200, { "Content-Type": "application/json" }, '{"count":0}']
    );
    pretender.get(
      "/salesforce/admin/guided-sync/topic-access.json",
      (request) => {
        checked = request.queryParams.convert_lead;
        return [204, {}, ""];
      }
    );
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onSave={{this.onSave}}
          @onClose={{this.onClose}}
        />
      </template>
    );
    const create = '[data-name="create_contact"] input';
    const convert = '[data-name="convert_lead"] input';
    assert.dom(convert).doesNotExist();
    await click(create);
    assert.dom(convert).isNotChecked();
    await click(convert);
    assert.strictEqual(checked, "true");
    await click("#crm-editor-save");
    assert.true(saved.convert_lead);
    await click(create);
    assert.dom(convert).doesNotExist();
    await click(create);
    assert.dom(convert).isNotChecked();
    await click("#crm-editor-save");
    assert.false(saved.convert_lead);
  });

  test("rechecks topic permissions after Contact creation is enabled and lets the admin retry", async function (assert) {
    this.topicTargets = [{ provider: "salesforce", object: "Case" }];
    let granted = false;
    pretender.get(
      "/salesforce/admin/guided-sync/topic-access.json",
      (request) => {
        if (granted || request.queryParams.create_contact === "false") {
          return [204, {}, ""];
        }
        return [
          502,
          { "Content-Type": "application/json" },
          JSON.stringify({
            errors: ["Contact access is missing"],
            permission_help: {
              guidance: "Check Salesforce",
              settings_link: {
                url: "https://demo.my.salesforce.com/lightning/setup/PermSets/home",
                label: "Open Salesforce Permission Sets",
              },
              requirements: [{ text: "Create Contacts" }],
            },
          }),
        ];
      }
    );
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onClose={{this.onClose}}
          @onSave={{this.onSave}}
        />
      </template>
    );
    assert.dom(".crm-field-load-error").doesNotExist();
    assert.dom(".crm-permission-status").doesNotExist();
    await click('[data-name="create_contact"] input');
    assert.dom(".crm-field-load-error").includesText("Create Contacts");
    assert
      .dom(".crm-field-load-error a")
      .hasText("Open Salesforce Permission Sets")
      .hasAttribute(
        "href",
        "https://demo.my.salesforce.com/lightning/setup/PermSets/home"
      )
      .hasAttribute("target", "_blank");
    await click(".crm-field-load-error__retry");
    assert.dom(".crm-permission-status").doesNotExist();
    granted = true;
    await click(".crm-field-load-error__retry");
    assert.dom(".crm-permission-status").hasText("Permission check passed.");
    assert.true(
      this.owner
        .lookup("service:a11y")
        .announcementHistory.some(({ text }) =>
          text.includes("Permission check passed.")
        )
    );
    assert.dom(".crm-field-load-error").doesNotExist();
  });

  test("saves selected tag names and the Case schedule in the topic editor", async function (assert) {
    this.site.can_create_tag = true;
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      (request) => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          count: JSON.parse(request.requestBody).tag_ids.includes(1) ? 8 : 0,
        }),
      ]
    );
    let saved;
    this.onSave = (configuration) => {
      saved = configuration;
    };
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onClose={{this.onClose}}
          @onSave={{this.onSave}}
        />
      </template>
    );
    assert
      .dom(".sync-configuration-heading")
      .includesText("Send topics to CRM");
    await click("[data-test-edit-name]");
    assert.dom('[data-name="name"] input').hasValue("Send topics as cases");
    await fillIn('[data-name="name"] input', "Support cases");
    await click('.sync-configuration-heading button[type="submit"]');
    assert.dom(".sync-configuration-heading").includesText("Support cases");
    assert.dom(".d-floating-control-bar").includesText("Support cases");
    assert.dom('[data-name="provider"]').doesNotExist();
    const createContact = '[data-name="create_contact"] input[type=checkbox]';
    assert.dom(createContact).isNotChecked();
    await click(createContact);
    const chooser = selectKit(".form-kit__control-tag-chooser");
    await chooser.expand();
    await chooser.fillInFilter("new-crm-tag");
    await chooser.selectRowByValue("new-crm-tag");
    assert
      .dom('[data-name="tags"] .form-kit__container-help-text')
      .hasText("No existing topics match this selection");
    assert.dom('[data-name="backfill"]').doesNotExist();
    await chooser.fillInFilter("monkey");
    await chooser.selectRowByName("monkey");
    assert
      .dom('[data-name="tags"] .form-kit__container-help-text')
      .hasText("8 existing topics match this selection");
    assert
      .dom('[data-name="backfill"] label')
      .hasText("Include existing topics");
    await click(".d-floating-control-bar #crm-editor-save");
    assert.strictEqual(saved.provider, "salesforce");
    assert.strictEqual(saved.object, "Case");
    assert.strictEqual(saved.name, "Support cases");
    assert.true(saved.create_contact);
    assert.deepEqual(saved.tag_names, ["new-crm-tag"]);
    assert.deepEqual(saved.tag_ids, [1]);
    assert.strictEqual(saved.schedule, "manual");
    assert.false(saved.backfill);
  });

  test("offers a provider choice when two CRMs support topic sync", async function (assert) {
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      () => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({ count: 1 }),
      ]
    );
    this.topicTargets.push({ provider: "hubspot", object: "ticket" });
    pretender.get("/salesforce/admin/hubspot/topic-access.json", () => [
      204,
      {},
      "",
    ]);
    let saved;
    this.onSave = (configuration) => {
      saved = configuration;
    };
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onClose={{this.onClose}}
          @onSave={{this.onSave}}
        />
      </template>
    );

    assert
      .dom('[data-name="provider"] select')
      .isEnabled()
      .hasValue("salesforce");
    await formKit().field("provider").select("hubspot");
    assert
      .dom(".sync-configuration-heading")
      .includesText("Send topics to CRM");
    assert
      .dom(".d-floating-control-bar")
      .includesText("Send topics as tickets");
    assert.dom('[data-name="convert_lead"]').doesNotExist();
    await click('[data-name="create_contact"] input[type=checkbox]');
    const chooser = selectKit(".form-kit__control-tag-chooser");
    await chooser.expand();
    await chooser.selectRowByName("monkey");
    await click(".d-floating-control-bar #crm-editor-save");
    assert.strictEqual(saved.provider, "hubspot");
    assert.strictEqual(saved.object, "ticket");
    assert.strictEqual(saved.name, "Send topics as tickets");
    assert.true(saved.create_contact);
    assert.false("convert_lead" in saved);
  });

  test("shows the topic sync card only when a provider supports it", async function (assert) {
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @topicTargets={{this.topicTargets}}
          @pullTargets={{this.pullTargets}}
          @providers={{this.allProviders}}
        />
      </template>
    );
    assert
      .dom("[data-test-sync-users]")
      .hasText("Send users to CRM", "offers to send users");
    assert.dom("[data-test-pull-crm]").isEnabled("offers to pull from the CRM");
    assert.dom("[data-test-sync-posts]").isEnabled();

    this.set("topicTargets", []);
    await rerender();
    assert.dom("[data-test-sync-posts]").doesNotExist();
    assert
      .dom(".salesforce-sync-configurations")
      .doesNotIncludeText("Send topics to CRM");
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
          @topicTargets={{this.topicTargets}}
          @providers={{this.providers}}
          @records={{this.records}}
        />
      </template>
    );
    await click(NEW_MENU);
    assert.dom(newOption("posts")).includesText("Send topics to CRM");
    await click(NEW_MENU);
    this.set("topicTargets", []);
    await click(NEW_MENU);
    assert.dom(newOption("posts")).doesNotExist();
  });

  test("shows when each configuration last synced", async function (assert) {
    this.records = [
      { ...createSyncConfiguration(), id: "new", name: "New sync" },
      {
        ...createSyncConfiguration(),
        id: "running",
        name: "Running sync",
        object: "Contact",
        sync_status: {
          last_synced_at: new Date(
            Date.now() - 2 * 60 * 60 * 1000
          ).toISOString(),
        },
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
      .dom('[data-test-configuration="new"] [data-test-sync-status]')
      .hasText("Not synced yet", "says when a configuration has never run");
    assert
      .dom('[data-test-configuration="running"] [data-test-sync-status]')
      .hasText("Synced 2h", "says when a configuration last ran");
  });

  test("shows CRM logos only when rows can belong to different CRMs", async function (assert) {
    this.salesforceOnly = [
      { ...createSyncConfiguration(), id: "lead", name: "Lead sync" },
    ];
    await render(
      <template>
        <CrmSyncConfigurations
          @targets={{this.targets}}
          @providers={{this.providers}}
          @records={{this.salesforceOnly}}
        />
      </template>
    );
    assert
      .dom('[data-test-configuration="lead"] .d-icon-fab-salesforce')
      .doesNotExist("hides the logo when the only CRM owns every sync");

    this.withLeftover = [
      ...this.salesforceOnly,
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
          @providers={{this.providers}}
          @records={{this.withLeftover}}
        />
      </template>
    );
    assert
      .dom('[data-test-configuration="lead"] .d-icon-fab-salesforce')
      .exists("shows the logo once a sync belongs to another CRM");
    assert
      .dom('[data-test-configuration="hubspot"] .d-icon-fab-hubspot')
      .exists("shows the other CRM's logo too");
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
      .dom('[data-test-configuration="lead"] [data-test-row-error]')
      .doesNotExist("successful configurations show no error");
    assert
      .dom('[data-test-configuration="contact"] [data-test-row-error]')
      .doesNotExist();
    assert
      .dom(
        '[data-test-configuration="stale-connection"] [data-test-sync-status]'
      )
      .hasText("Connection changed", "flags a changed CRM connection");
    assert
      .dom('[data-test-configuration="stale-connection"] [data-test-row-error]')
      .hasText("Save it again to resume syncing.", "says how to fix it");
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
      .dom('[data-test-configuration="hubspot"] .d-icon-fab-hubspot')
      .exists("shows the CRM logo");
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
      .doesNotIncludeText("Salesforce");
  });
});
