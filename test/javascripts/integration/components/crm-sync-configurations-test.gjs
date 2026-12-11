import { click, fillIn, find, render, waitUntil } from "@ember/test-helpers";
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
  registerSyncProvider,
  topicTarget,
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

  test("the new topic editor shows its defaults and cancels without confirmation", async function (assert) {
    this.onClose = () => assert.step("closed");
    this.topicTargets = [{ provider: "salesforce", object: "Case" }];
    await render(
      <template>
        <CrmTopicSyncConfiguration
          @record={{this.record}}
          @targets={{this.topicTargets}}
          @onClose={{this.onClose}}
          @onSave={{this.onSave}}
        />
        <DialogHolder />
      </template>
    );
    assert.dom('[data-name="provider"] select').hasValue("salesforce");
    assert.dom('[data-name="provider"] option').hasText("Salesforce");
    assert.dom('[data-name="tag_names"]').exists();
    assert.dom('[data-name="backfill"]').doesNotExist();
    assert
      .dom('[data-name="tag_names"] .form-kit__container-help-text')
      .doesNotExist();
    assert
      .dom('[data-name="schedule"] option[value="manual"]')
      .hasText("No scheduled refresh");
    await click(".d-floating-control-bar .btn-default");
    assert.verifySteps(["closed"]);
  });

  test("previews and saves a category without requiring tags", async function (assert) {
    this.record = {
      provider: "salesforce",
      object: "Case",
      tag_names: [],
      schedule: "manual",
    };
    this.topicTargets = [this.record];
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
      .dom('[data-name="tag_names"] .form-kit__container-help-text')
      .hasText("3 existing topics match this selection");
    assert
      .dom('[data-name="backfill"] label')
      .hasText("Include existing topics");
    await click("#crm-editor-save");
    assert.verifySteps(["saved"]);
  });

  test("Save waits for the permission check without displaying a validation error", async function (assert) {
    this.record = {
      provider: "salesforce",
      object: "Case",
      tag_names: ["support"],
      schedule: "manual",
    };
    this.topicTargets = [this.record];
    this.onSave = () => assert.step("saved");
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      () => [200, { "Content-Type": "application/json" }, '{"count":0}']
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
    await waitUntil(() => pending && find("#crm-editor-save"));
    assert.dom('[data-name="schedule"] select').isEnabled();
    assert.dom(".crm-topic-sync-configuration .spinner").doesNotExist();
    find("#crm-editor-save").click();
    await waitUntil(
      () => find(".d-floating-control-bar .btn-default").disabled
    );
    assert.dom(".form-kit__errors-summary").doesNotExist();
    assert.verifySteps([]);
    pretender.resolve(pending);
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
      tag_names: ["support"],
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

  test("switching topic providers uses the selected provider's defaults and access check", async function (assert) {
    const salesforce = { provider: "salesforce", object: "Case" };
    const other = { provider: "example-topics", object: "ticket" };
    const accessUrl = "/example/topic-access.json";
    registerSyncProvider(other.provider, {
      name: "Example CRM",
      topics: {
        ticket: {
          ...topicTarget(salesforce),
          defaultName: "salesforce.guided_sync.send_posts_to_crm",
          accessUrl,
        },
      },
    });
    this.topicTargets = [salesforce, other];
    let checks = 0;
    pretender.get(accessUrl, () => {
      checks++;
      return [204, {}, ""];
    });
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
    await formKit().field("provider").select(other.provider);
    assert.dom(".sync-configuration-heading").includesText("Send posts to CRM");
    assert.strictEqual(checks, 1);
    await click('[data-name="create_contact"] input');
    assert.strictEqual(checks, 2);
  });

  test("saves selected tag names and the Case schedule in the topic editor", async function (assert) {
    this.site.can_create_tag = true;
    pretender.post(
      "/salesforce/admin/guided-sync/matching-topic-count.json",
      (request) => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          count: JSON.parse(request.requestBody).tag_names.includes("monkey")
            ? 8
            : 0,
        }),
      ]
    );
    this.topicTargets = [{ provider: "salesforce", object: "Case" }];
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
      .includesText("Send topics as cases");
    await click("[data-test-edit-name]");
    await fillIn('[data-name="name"] input', "Support cases");
    await click('.sync-configuration-heading button[type="submit"]');
    assert.dom(".d-floating-control-bar").includesText("Support cases");
    const createContact = '[data-name="create_contact"] input[type=checkbox]';
    assert.dom(createContact).isNotChecked();
    await click(createContact);
    const chooser = selectKit(".form-kit__control-tag-chooser");
    await chooser.expand();
    await chooser.fillInFilter("new-crm-tag");
    await chooser.selectRowByValue("new-crm-tag");
    assert
      .dom('[data-name="tag_names"] .form-kit__container-help-text')
      .hasText("No existing topics match this selection");
    assert.dom('[data-name="backfill"]').doesNotExist();
    await chooser.fillInFilter("monkey");
    await chooser.selectRowByName("monkey");
    assert
      .dom('[data-name="tag_names"] .form-kit__container-help-text')
      .hasText("8 existing topics match this selection");
    assert
      .dom('[data-name="backfill"] label')
      .hasText("Include existing topics");
    await click(".d-floating-control-bar #crm-editor-save");
    assert.strictEqual(saved.provider, "salesforce");
    assert.strictEqual(saved.object, "Case");
    assert.strictEqual(saved.name, "Support cases");
    assert.true(saved.create_contact);
    assert.deepEqual(saved.tag_names, ["new-crm-tag", "monkey"]);
    assert.strictEqual(saved.schedule, "manual");
    assert.false(saved.backfill);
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
    assert.dom(newOption("posts")).includesText("Send posts to CRM");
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
