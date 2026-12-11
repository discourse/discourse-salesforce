import {
  clearRender,
  click,
  fillIn as fillInput,
  find,
  findAll,
  focus,
  render,
  settled,
  triggerKeyEvent,
  waitUntil,
} from "@ember/test-helpers";
import { module, test } from "qunit";
import sinon from "sinon";
import DialogHolder from "discourse/dialog-holder/components/dialog-holder";
import { setupRenderingTest } from "discourse/tests/helpers/component-test";
import pretender from "discourse/tests/helpers/create-pretender";
import formKit from "discourse/tests/helpers/form-kit-helper";
import CrmInboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-inbound-sync-configuration";
import CrmOutboundSyncConfiguration from "discourse/plugins/discourse-salesforce/discourse/components/crm-outbound-sync-configuration";
import exampleBase from "discourse/plugins/discourse-salesforce/discourse/lib/hubspot/sync-provider";
import {
  createSyncConfiguration,
  registerSyncProvider,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";
import selectSyncGroups from "../../helpers/select-sync-groups";
import { SALESFORCE_FIELDS } from "../../helpers/sync-fields-fixtures";

module(
  "Integration | Component | CrmOutboundSyncConfiguration",
  function (hooks) {
    setupRenderingTest(hooks);
    hooks.beforeEach(function () {
      this.targets = [
        { provider: "salesforce", object: "Lead" },
        { provider: "salesforce", object: "Contact" },
      ];
      pretender.get("/salesforce/admin/guided-sync/groups.json", (request) => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          groups: this.groups.filter((group) =>
            group.name.includes(request.queryParams.q || "")
          ),
        }),
      ]);
      pretender.get("/salesforce/admin/guided-sync/fields.json", (request) => {
        this.requestedObject = request.queryParams.object;
        return [
          200,
          { "Content-Type": "application/json" },
          JSON.stringify({
            access_warnings: this.accessWarnings || [],
            custom_sources: this.customSources || [],
            fields: SALESFORCE_FIELDS.map((field) => ({
              name: field.id,
              updateable: field.id !== this.readOnlyOnUpdate,
              type:
                field.type === "number"
                  ? "double"
                  : field.type === "date"
                    ? "date"
                    : "string",
            })),
          }),
        ];
      });
      this.groups = [
        { id: 1, name: "community-members", user_count: 248 },
        { id: 2, name: "customers", user_count: 86 },
        { id: 3, name: "partners", user_count: 32 },
      ];
    });

    test("shows object and mapped field warnings and rechecks them on refresh", async function (assert) {
      this.accessWarnings = ["Lead create access is missing."];
      const announce = sinon.spy(this.owner.lookup("service:a11y"), "announce");
      this.readOnlyOnUpdate = "LastName";
      await render(
        <template>
          <CrmOutboundSyncConfiguration @targets={{this.targets}} />
        </template>
      );
      assert.dom(".alert-warning").hasText(this.accessWarnings[0]);
      assert.dom(".alert-warning").exists({ count: 2 });
      assert.true(
        announce.calledWith(
          "Lead create access is missing. The integration cannot change LastName on an existing record."
        )
      );
      assert
        .dom(".salesforce-sync-configuration__form")
        .includesText(
          "The integration cannot change LastName on an existing record."
        );
      await click("[data-test-refresh-fields]");
      assert.dom(".crm-permission-status").doesNotExist();
      this.accessWarnings = [];
      this.readOnlyOnUpdate = null;
      await click("[data-test-refresh-fields]");
      assert.dom(".alert-warning").doesNotExist();
      assert.dom(".crm-permission-status").hasText("Permission check passed.");
    });

    test("offers configured CRM targets and resets mappings when switching providers", async function (assert) {
      this.targets.push({ provider: "hubspot", object: "contact" });
      const requests = [];
      pretender.get("/salesforce/admin/hubspot/properties.json", (request) => {
        requests.push({ ...request.queryParams });
        return [
          200,
          { "Content-Type": "application/json" },
          JSON.stringify({
            fields: ["email", "firstname", "lastname"].map((name) => ({
              name,
              label: name === "firstname" ? "First name" : name,
              type: "string",
            })),
          }),
        ];
      });
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      assert
        .dom('[data-name="target"] option[value="salesforce:Lead"]')
        .hasText("Salesforce - Leads", "labels Salesforce Leads");
      assert
        .dom('[data-name="target"] option[value="salesforce:Contact"]')
        .hasText("Salesforce - Contacts", "labels Salesforce Contacts");
      assert
        .dom('[data-name="target"] option[value="hubspot:contact"]')
        .hasText("HubSpot - Contacts", "offers HubSpot Contacts");
      await fillInput('[data-name="target"] select', "hubspot:contact");
      assert.strictEqual(
        requests.at(-1).provider,
        "hubspot",
        "loads the selected provider's metadata"
      );
      assert
        .dom(".salesforce-sync-configuration__locked-mapping code")
        .hasText("email", "uses HubSpot's email property");
      assert
        .dom('[data-name="mappings.0.policy"]')
        .includesText(
          "HubSpot",
          "names the selected CRM in the ownership menu"
        );
      assert
        .dom('[data-name="mappings.0.destination"]')
        .includesText("First name");
      await click("#crm-editor-save");
      assert.strictEqual(saved.length, 1, "saves the HubSpot guide");
      assert.strictEqual(saved[0].provider, "hubspot", "persists the provider");
      assert.strictEqual(saved[0].object, "contact", "persists the object");
      assert.deepEqual(
        saved[0].mappings.map((mapping) => mapping.destination),
        ["firstname", "lastname"],
        "uses HubSpot defaults without Salesforce fields"
      );
      await formKit().field("target").select("salesforce:Lead");
      assert
        .dom('[data-name="mappings.3.value"] input')
        .hasValue("Unknown", "restores Salesforce Lead defaults");
    });

    test("starts with HubSpot when it is the only configured provider", async function (assert) {
      this.targets = [{ provider: "hubspot", object: "contact" }];
      pretender.get("/salesforce/admin/hubspot/properties.json", () => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          fields: ["email", "firstname", "lastname"].map((name) => ({
            name,
            type: "string",
          })),
        }),
      ]);
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      assert
        .dom('[data-name="target"] select')
        .hasValue("hubspot:contact", "defaults to the available provider");
      assert
        .dom('[data-name="target"] option')
        .exists({ count: 1 }, "hides unconfigured provider targets");
      assert
        .dom('[data-name="target"] option[value="hubspot:contact"]')
        .exists("retains the configured target");
    });

    test("keeps mapping rows distinct when returning to Salesforce Leads", async function (assert) {
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      await formKit().field("target").select("salesforce:Contact");
      for (let index = 0; index < 3; index++) {
        await click("[data-test-add-mapping]");
      }
      await formKit().field("target").select("salesforce:Lead");
      const rows = findAll("[data-test-mapping]");
      assert.strictEqual(
        rows.length,
        7,
        "preserves custom rows and restores Company"
      );
      assert.strictEqual(
        new Set(rows.map((row) => row.dataset.testMapping)).size,
        rows.length,
        "uses a distinct ID for every row"
      );
    });

    test("configuration naming is optional and edited from the heading", async function (assert) {
      this.save = () => {};
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );

      assert
        .dom(".d-page-subheader__title")
        .hasText("Send users as leads", "provides a default name");
      assert
        .dom('[data-name="name"]')
        .doesNotExist("keeps naming out of Choose users");

      await click("[data-test-edit-name]");
      assert
        .dom(
          ".salesforce-sync-configuration__heading .sync-configuration-heading__form"
        )
        .exists("edits the name in the heading");
      assert
        .dom(".d-page-subheader__title")
        .doesNotExist("replaces the title while editing");
      await fillInput(
        ".sync-configuration-heading__form input",
        "Customer contacts"
      );
      await click('.sync-configuration-heading__form button[type="submit"]');
      assert
        .dom(".d-page-subheader__title")
        .hasText("Customer contacts", "applies the name");
      assert
        .dom(".sync-configuration-heading__form")
        .doesNotExist("closes the editor");

      await click("[data-test-edit-name]");
      await fillInput(
        ".sync-configuration-heading__form input",
        "Discarded name"
      );
      await click(".sync-configuration-heading__actions .btn-transparent");
      assert
        .dom(".d-page-subheader__title")
        .hasText("Customer contacts", "cancel preserves the name");
      await click("[data-test-edit-name]");
      await fillInput(
        ".sync-configuration-heading__form input",
        "Discard with Escape"
      );
      await triggerKeyEvent(
        ".sync-configuration-heading__form input",
        "keydown",
        "Escape"
      );
      assert
        .dom(".d-page-subheader__title")
        .hasText("Customer contacts", "Escape discards the inline edit");
    });

    test("shows a mapping the server refuses next to its field", async function (assert) {
      this.save = () => ({
        mappingError: { index: 1, message: "This would copy a value back." },
      });
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );

      await selectSyncGroups("customers");
      await click("#crm-editor-save");

      assert
        .dom('[data-name="mappings.1.destination"] .form-kit__errors')
        .includesText(
          "This would copy a value back.",
          "shows the server's message on the refused mapping"
        );
    });

    test("generates and saves names from the selected groups and object", async function (assert) {
      let saved;
      this.save = (configuration) => {
        saved = configuration;
        return true;
      };
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );

      for (const [object, label] of [
        ["Lead", "leads"],
        ["Contact", "contacts"],
      ]) {
        await formKit().field("target").select(`salesforce:${object}`);
        await selectSyncGroups();
        assert
          .dom(".d-page-subheader__title")
          .hasText(`Send users as ${label}`);
        await selectSyncGroups("customers");
        assert
          .dom(".d-page-subheader__title")
          .hasText(`Send members of customers as ${label}`);
        await selectSyncGroups("customers", "partners");
        assert
          .dom(".d-page-subheader__title")
          .hasText(`Send group members as ${label}`);
      }

      await click("[data-test-edit-name]");
      await click('.sync-configuration-heading__form button[type="submit"]');
      await selectSyncGroups("partners");
      assert
        .dom(".d-page-subheader__title")
        .hasText(
          "Send members of partners as contacts",
          "confirming the default keeps it automatic"
        );
      await click("#crm-editor-save");
      assert.strictEqual(saved.name, "Send members of partners as contacts");
    });

    test("shortens generated names and recognizes them when editing", async function (assert) {
      const groupName = "a".repeat(60);
      this.groups = [{ id: 1, name: groupName }];
      this.record = {
        ...createSyncConfiguration(),
        id: "saved",
        object: "Contact",
        group_ids: [1],
        groups: [groupName],
        name: `Send members of ${"a".repeat(31)}… as contacts`,
      };
      let saved;
      this.save = (configuration) => {
        saved = configuration;
        return true;
      };
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @record={{this.record}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      assert.dom(".d-page-subheader__title").hasText(this.record.name);
      await click("#crm-editor-save");
      assert.strictEqual(saved.name.length, 60);
      assert.strictEqual(saved.name, this.record.name);
      await selectSyncGroups();
      assert
        .dom(".d-page-subheader__title")
        .hasText("Send users as contacts", "recognizes the shortened default");
      await selectSyncGroups(groupName);
      assert.dom(".d-page-subheader__title").hasText(this.record.name);
    });

    test("empty groups remain saveable", async function (assert) {
      this.groups = [{ id: 2, name: "customers", user_count: 0 }];
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      await click("#crm-editor-save");
      assert.deepEqual(
        saved.map((configuration) => configuration.group_ids),
        [[2]],
        "saves the selected empty group"
      );
    });

    test("implicit submission disables discard while the save is pending", async function (assert) {
      const pending = Promise.withResolvers();
      let saves = 0;
      this.save = () => {
        saves++;
        return pending.promise;
      };
      this.cancel = () => {};
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
            @onClose={{this.cancel}}
          />
        </template>
      );
      await selectSyncGroups("customers");

      const submit = find(
        ".salesforce-sync-configuration__form input[type=submit]"
      );
      submit.click();
      try {
        await waitUntil(() => saves === 1);
        assert.dom(".d-floating-control-bar .btn-default").isDisabled();
        assert.dom("#crm-editor-save").isDisabled();
        submit.click();
      } finally {
        pending.resolve(true);
        await settled();
      }

      assert.strictEqual(saves, 1);
      assert.dom(".d-floating-control-bar .btn-default").isEnabled();
    });

    test("a new configuration cancels without confirmation until something is entered", async function (assert) {
      let closed = 0;
      this.close = () => closed++;
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onClose={{this.close}}
          /><DialogHolder />
        </template>
      );
      assert
        .dom(".d-floating-control-bar .btn-default")
        .hasText("Cancel", "offers to cancel rather than discard changes");
      assert
        .dom("#crm-editor-save")
        .hasText("Create and send", "offers to create rather than save");
      await click(".d-floating-control-bar .btn-default");
      assert.dom(".dialog-body").doesNotExist("has nothing to confirm");
      assert.strictEqual(closed, 1, "closes immediately");

      await selectSyncGroups("customers");
      await click(".d-floating-control-bar .btn-default");
      assert.strictEqual(closed, 1, "does not close immediately");
      assert
        .dom(".dialog-body")
        .includesText(
          "It has not been created yet. What you entered will be lost.",
          "explains that the configuration will not be created"
        );
      await click(".dialog-footer .btn-default");
      assert.strictEqual(closed, 1, "Keep editing preserves the configuration");
      assert
        .dom('[data-name="group_ids"]')
        .includesText("customers", "retains entered values");
      await click(".d-floating-control-bar .btn-default");
      await click(".dialog-footer .btn-danger");
      assert.strictEqual(closed, 2, "only closes after confirmation");
    });

    test("a saved configuration offers to save or discard only once it has changes", async function (assert) {
      this.record = {
        ...createSyncConfiguration(),
        id: "saved",
        name: "Lead sync",
        group_ids: [3],
        groups: ["partners"],
      };
      let closed = 0;
      this.close = () => closed++;
      this.save = () => false;
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @record={{this.record}}
            @groups={{this.groups}}
            @onSave={{this.save}}
            @onClose={{this.close}}
          /><DialogHolder />
        </template>
      );
      assert
        .dom(".d-floating-control-bar")
        .doesNotExist("has nothing to save yet");

      await selectSyncGroups("customers");
      assert
        .dom(".d-floating-control-bar .btn-default")
        .hasText("Discard changes", "offers to discard the changes");
      assert
        .dom("#crm-editor-save")
        .hasText("Save configuration", "offers to save the changes");

      await click("#crm-editor-save");
      assert
        .dom(".d-floating-control-bar")
        .exists("keeps the changes available after a refused save");
      assert.strictEqual(closed, 0, "stays open after a refused save");

      await click(".d-floating-control-bar .btn-default");
      assert
        .dom(".dialog-body")
        .includesText(
          "Your unsaved configuration changes will be lost.",
          "explains what will be discarded"
        );
      await click(".dialog-footer .btn-danger");
      assert.strictEqual(closed, 1, "closes after confirmation");
    });

    test("closes after a successful save", async function (assert) {
      let closed = 0;
      this.close = () => closed++;
      this.save = () => true;
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
            @onClose={{this.close}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      await click("#crm-editor-save");
      assert.strictEqual(closed, 1, "closes once the save succeeds");
    });

    test("keeps the save pending until the editor has closed", async function (assert) {
      const closing = Promise.withResolvers();
      let saves = 0;
      this.save = () => {
        saves++;
        return true;
      };
      this.close = () => closing.promise;
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
            @onClose={{this.close}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      find("#crm-editor-save").click();
      try {
        await waitUntil(() => saves === 1);
        await waitUntil(() => find("#crm-editor-save").disabled);
        find(".salesforce-sync-configuration__form input[type=submit]").click();
        assert
          .dom(".d-floating-control-bar .btn-default")
          .isDisabled("cannot cancel a configuration that was created");
      } finally {
        closing.resolve();
        await settled();
      }
      assert.strictEqual(saves, 1, "does not create the configuration twice");
    });

    test("pressing Enter does not save a configuration that has no changes", async function (assert) {
      this.record = {
        ...createSyncConfiguration(),
        id: "saved",
        name: "Lead sync",
        group_ids: [3],
        groups: ["partners"],
      };
      let saves = 0;
      this.save = () => {
        saves++;
        return true;
      };
      this.close = () => {};
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @record={{this.record}}
            @groups={{this.groups}}
            @onSave={{this.save}}
            @onClose={{this.close}}
          />
        </template>
      );
      find(".salesforce-sync-configuration__form input[type=submit]").click();
      await settled();
      assert.strictEqual(saves, 0, "has nothing to save");
    });

    test("keeps the configuration name focused while typing", async function (assert) {
      this.save = () => {};
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await click("[data-test-edit-name]");
      const selector = '[data-name="name"] input';
      await focus(selector);
      await fillInput(selector, "New");
      assert.dom(selector).isFocused("stays focused after the first change");
      await fillInput(selector, "New configuration name");
      assert.dom(selector).isFocused("stays focused after later changes");
      assert
        .dom(selector)
        .hasValue("New configuration name", "keeps what was typed");
    });

    test("validates required groups and incomplete rows when Save is clicked", async function (assert) {
      let saved;
      this.save = (configuration) => {
        saved = configuration;
        return true;
      };
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      assert
        .dom("#crm-editor-save")
        .isEnabled("lets the administrator submit for validation");
      assert
        .dom(".form-kit__errors-summary")
        .doesNotExist("does not validate on entry");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Discourse groups", "identifies the required group");
      assert.strictEqual(
        saved,
        undefined,
        "does not save an invalid configuration"
      );
      await selectSyncGroups("customers");
      await click("[data-test-add-mapping]");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("CRM field", "identifies the unfinished row");
      assert.strictEqual(saved, undefined, "does not save unfinished mappings");
      await click("[data-test-remove-mapping='7']");
      await click("#crm-editor-save");
      assert.deepEqual(saved.group_ids, [2], "saves the valid configuration");
    });

    test("new mapping rows do not show errors until submitted", async function (assert) {
      this.record = { ...createSyncConfiguration(), group_ids: [2] };
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @record={{this.record}}
          />
        </template>
      );
      await click("[data-test-add-mapping]");
      assert.dom("#crm-editor-save").isEnabled("keeps Save available");
      assert
        .dom(".form-kit__errors-summary")
        .doesNotExist("does not show an immediate error");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("shows errors after submission");
    });

    test("required Salesforce mappings use the FormKit error summary", async function (assert) {
      this.record = { ...createSyncConfiguration(), group_ids: [2] };
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @record={{this.record}}
          />
        </template>
      );
      await click("[data-test-remove-mapping='6']");
      assert
        .dom(".form-kit__errors-summary")
        .doesNotExist("does not warn while editing");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Map Company before saving.");
      await click("[data-test-remove-mapping='2']");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Map LastName before saving.");
      assert
        .dom(".alert-error")
        .doesNotExist("does not duplicate the summary below mappings");
    });

    test("source picker filters grouped fields and highlights the selected source", async function (assert) {
      this.customSources = [
        { id: "user_field_42", name: "Job title", type: "text" },
      ];
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      await click(
        '[data-name="mappings.0.source"] .form-kit__control-menu-trigger'
      );
      assert
        .dom(".salesforce-source-menu__group")
        .exists(
          { count: 4 },
          "groups user details, activity, custom fields and custom values"
        );
      assert
        .dom('.form-kit__control-menu-item[data-value="first"] .--selected')
        .exists("highlights the current source");
      await fillInput(".salesforce-source-menu__search input", "website");
      assert
        .dom(".salesforce-source-menu__option")
        .exists({ count: 1 }, "filters by display name");
      await click('.form-kit__control-menu-item[data-value="website"] button');
      assert
        .dom('[data-name="mappings.0.source"]')
        .includesText("Website", "selects the profile website");
      await click(
        '[data-name="mappings.0.source"] .form-kit__control-menu-trigger'
      );
      await fillInput(".salesforce-source-menu__search input", "bio");
      await click('.form-kit__control-menu-item[data-value="bio"] button');
      assert
        .dom('[data-name="mappings.0.source"]')
        .includesText("Bio", "offers the profile bio");
      await click(
        '[data-name="mappings.0.source"] .form-kit__control-menu-trigger'
      );
      await fillInput(".salesforce-source-menu__search input", "job");
      assert
        .dom(".salesforce-source-menu__option")
        .includesText("Job title", "searches configured custom field labels");
      await fillInput(".salesforce-source-menu__search input", "no-such-field");
      assert
        .dom(".salesforce-source-menu__option")
        .doesNotExist("clears non-matching options");
      assert
        .dom(".form-kit__control-menu-content .dropdown-menu")
        .includesText("No matching Discourse fields.", "shows an empty state");
    });

    test("mapping offers stored metrics and discovered custom fields with type validation", async function (assert) {
      pretender.get("/salesforce/admin/guided-sync/fields.json", () => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          fields: [
            ...SALESFORCE_FIELDS.map((field) => ({
              name: field.id,
              type: field.type === "number" ? "double" : "string",
            })),
            { name: "Posts_Read__c", type: "double" },
            { name: "Role__c", type: "string" },
          ],
          custom_sources: [
            { id: "user_field_42", name: "Job title", type: "text" },
          ],
        }),
      ]);
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      await click("[data-test-add-mapping]");
      await formKit().field("mappings.4.source").select("posts_read30");
      await formKit().field("mappings.4.destination").select("Posts_Read__c");
      await click("#crm-editor-save");
      assert.strictEqual(saved.length, 1, "saves a compatible numeric mapping");
      assert.propContains(saved[0].mappings[4], {
        source: "posts_read30",
        destination: "Posts_Read__c",
        policy: "overwrite",
      });
      await formKit().field("mappings.4.source").select("user_field_42");
      assert
        .dom('[data-name="mappings.4.source"]')
        .includesText("Job title", "labels configured fields");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Job title (text) cannot map to Posts_Read__c (number)");
      assert.strictEqual(
        saved.length,
        1,
        "blocks an incompatible custom-field mapping"
      );
      await formKit().field("mappings.4.destination").select("Role__c");
      await click("#crm-editor-save");
      assert.strictEqual(
        saved.length,
        2,
        "saves the repaired custom-field mapping"
      );
      assert.propContains(saved[1].mappings[4], {
        source: "user_field_42",
        destination: "Role__c",
        policy: "overwrite",
      });
    });

    test("saves static text with the selected ownership policy", async function (assert) {
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      assert
        .dom('[data-name="mappings.4.source"]')
        .doesNotExist("does not add an extra mapping by default");
      await click("[data-test-add-mapping]");
      await formKit().field("mappings.4.source").select("static");
      await formKit().field("mappings.4.destination").select("LeadSource");
      await formKit().field("mappings.4.value").fillIn("");
      await click("#crm-editor-save");
      assert.dom(".form-kit__errors-summary").exists("requires a static value");
      assert.strictEqual(saved.length, 0, "does not submit blank static text");
      await formKit().field("mappings.4.value").fillIn("Discourse");
      await formKit().field("mappings.4.policy").select("overwrite");
      assert
        .dom('[data-name="mappings.4.value"] input')
        .hasValue("Discourse", "retains static text after changing ownership");
      await click("#crm-editor-save");
      assert.strictEqual(saved.length, 1);
      assert.propContains(saved[0].mappings[4], {
        source: "static",
        value: "Discourse",
        destination: "LeadSource",
        policy: "overwrite",
      });
    });

    test("Lead company defaults to editable static text and can use a custom field", async function (assert) {
      this.customSources = [
        { id: "user_field_42", name: "Company", type: "text" },
      ];
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      assert
        .dom('[data-name="mappings.3.source"]')
        .includesText("Static text", "makes the default explicit");
      assert
        .dom('[data-name="mappings.3.value"] input')
        .hasValue("Unknown", "provides a fallback for new Leads");
      await formKit().field("mappings.3.value").fillIn("None");
      await click(
        '[data-name="mappings.3.source"] .form-kit__control-menu-trigger'
      );
      assert
        .dom('.form-kit__control-menu-item[data-value="company"]')
        .doesNotExist("does not offer an invented built-in Company field");
      await click(
        '.form-kit__control-menu-item[data-value="user_field_42"] button'
      );
      assert
        .dom('[data-name="mappings.3.source"]')
        .includesText("Company", "supports the discovered custom field");
      assert
        .dom('[data-name="mappings.3.value"]')
        .doesNotExist("hides static text when remapped");
      await click("#crm-editor-save");
      assert.strictEqual(saved.length, 1, "submits the custom Company mapping");
      assert.propContains(saved[0].mappings[3], {
        source: "user_field_42",
        destination: "Company",
        policy: "keep",
      });
      await formKit().field("target").select("salesforce:Contact");
      assert
        .dom('[data-name="mappings.3.source"]')
        .doesNotExist("Contacts do not require Company");
      await formKit().field("target").select("salesforce:Lead");
      assert
        .dom('[data-name="mappings.3.value"] input')
        .hasValue("Unknown", "restores the explicit Lead default");
    });

    test("backfill label handles missing counts and uses the selected group's real count", async function (assert) {
      this.groups = [
        { id: 2, name: "customers", user_count: 86 },
        { id: 4, name: "empty", user_count: 0 },
        { id: 5, name: "unknown" },
      ];
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      assert.dom("#crm-editor-save").hasText("Create and send");
      await click('[data-name="backfill"] input');
      assert.dom("#crm-editor-save").hasText("Create configuration");
      await click('[data-name="backfill"] input');
      assert.dom("#crm-editor-save").hasText("Create and send");
      await selectSyncGroups("unknown");
      assert
        .dom('[data-name="backfill"]')
        .includesText(
          "Send existing group members on activation",
          "does not interpolate a missing count"
        );
      await selectSyncGroups("customers");
      assert
        .dom('[data-name="backfill"]')
        .includesText(
          "Send 86 existing group members",
          "uses the selected group's count"
        );
      await selectSyncGroups("empty");
      assert
        .dom('[data-name="backfill"]')
        .includesText(
          "Send 0 existing group members",
          "preserves a real zero count"
        );
    });

    test("new Contact mappings use standard fields and saved mappings identify unavailable fields", async function (assert) {
      pretender.get("/salesforce/admin/guided-sync/fields.json", () => [
        200,
        { "Content-Type": "application/json" },
        JSON.stringify({
          fields: ["FirstName", "LastName", "Description", "LeadSource"].map(
            (name) => ({ name, type: "string" })
          ),
        }),
      ]);
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      await formKit().field("target").select("salesforce:Contact");
      await click("#crm-editor-save");
      assert.strictEqual(
        saved.length,
        1,
        "saves the standard Contact defaults"
      );
      assert.strictEqual(saved[0].object, "Contact");
      assert.deepEqual(
        saved[0].mappings.map((mapping) => mapping.destination),
        ["FirstName", "LastName", "Description"]
      );
      this.record = {
        ...createSyncConfiguration(),
        id: "saved",
        group_ids: [2],
        object: "Contact",
      };
      this.record.mappings.push({
        id: 8,
        source: "posts",
        destination: "Posts_Created__c",
        policy: "overwrite",
      });
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @record={{this.record}}
            @onSave={{this.save}}
          />
        </template>
      );
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText(
          "Unavailable CRM fields: Company",
          "names missing saved destinations without removing them"
        );
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Unavailable CRM fields: Posts_Created__c");
      assert.strictEqual(
        saved.length,
        1,
        "blocks saved mappings with unavailable destinations"
      );
      assert
        .dom('[data-name="mappings.3.destination"]')
        .includesText("Company", "retains the unavailable mapping for repair");
    });

    test("reloads metadata when the target changes and allows retrying failures", async function (assert) {
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      await selectSyncGroups("customers");
      assert.strictEqual(this.requestedObject, "Lead");
      pretender.get("/salesforce/admin/guided-sync/fields.json", () => [
        502,
        {},
        "",
      ]);
      await formKit().field("target").select("salesforce:Contact");
      assert.dom(".salesforce-sync-configuration").includesText("502");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("prevents saving invalid data");
      pretender.get("/salesforce/admin/guided-sync/fields.json", (request) => {
        this.requestedObject = request.queryParams.object;
        return [
          200,
          { "Content-Type": "application/json" },
          JSON.stringify({
            fields: [{ name: "Contact_Only__c", type: "string" }],
          }),
        ];
      });
      await click(".crm-field-load-error__retry");
      assert.strictEqual(this.requestedObject, "Contact");
      assert.dom(".salesforce-sync-configuration").doesNotIncludeText("502");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("prevents saving invalid data");
    });

    test("both editors show permission guidance from an extension provider", async function (assert) {
      const announce = sinon.spy(this.owner.lookup("service:a11y"), "announce");
      const metadataUrl = "/example/fields.json";
      registerSyncProvider("example", {
        ...exampleBase,
        name: "Example CRM",
        enabledSetting: "example_enabled",
        metadataUrl,
        pull: { ...exampleBase.pull, metadataUrl },
      });
      this.targets = [{ provider: "example", object: "contact" }];
      pretender.get(metadataUrl, () => [
        502,
        { "Content-Type": "application/json" },
        JSON.stringify({
          errors: ["Example CRM denied access."],
          skip_error_prefix: true,
          permission_help: {
            guidance: "Check the Example CRM account.",
            requirements: [
              { text: "Read access" },
              { text: "people.read", code: true },
            ],
          },
        }),
      ]);
      for (const editor of [
        CrmOutboundSyncConfiguration,
        CrmInboundSyncConfiguration,
      ]) {
        this.editor = editor;
        await render(
          <template><this.editor @targets={{this.targets}} /></template>
        );
        assert
          .dom(".crm-field-load-error__notice")
          .includesText("Example CRM denied access.");
        assert
          .dom(".crm-field-load-error__guidance")
          .hasText("Check the Example CRM account.");
        assert.true(
          announce.calledWith(
            "Example CRM denied access. Check the Example CRM account. Read access people.read",
            "assertive"
          )
        );
        announce.resetHistory();
        assert.dom(".alert-error li").exists({ count: 2 });
        assert.dom(".alert-error code").hasText("people.read");
        assert
          .dom(".crm-field-load-error__retry")
          .hasText("Check access again");
        await clearRender();
      }
    });

    test("shows a server connection error returned as JSON text", async function (assert) {
      const message =
        "Salesforce denied access. Check the integration user’s object and field permissions, then retry.";
      pretender.get("/salesforce/admin/guided-sync/fields.json", () => [
        502,
        {},
        JSON.stringify({ errors: [message], error_type: "permissions" }),
      ]);
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
          />
        </template>
      );
      assert
        .dom(".salesforce-sync-configuration")
        .includesText(message, "explains how to resolve the connection error");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("prevents saving invalid data");
    });

    test("moving a destination requires repairing its previous mapping", async function (assert) {
      const saved = [];
      this.save = (configuration) => saved.push(structuredClone(configuration));
      await render(
        <template>
          <CrmOutboundSyncConfiguration
            @targets={{this.targets}}
            @groups={{this.groups}}
            @onSave={{this.save}}
          />
        </template>
      );
      await selectSyncGroups("customers");

      await formKit().field("mappings.3.destination").select("Description");
      assert
        .dom(
          '[data-name="mappings.2.destination"] .form-kit__control-menu-trigger'
        )
        .includesText("Choose a field", "clears the previous destination");
      assert
        .dom('[data-test-mapping="3"]')
        .includesText("This destination moved");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("prevents saving invalid data");

      await formKit().field("mappings.3.destination").select("Company");
      await formKit().field("mappings.2.destination").select("Description");
      await click("#crm-editor-save");
      assert.strictEqual(
        saved.length,
        1,
        "submits after repairing both destinations"
      );
      assert.deepEqual(
        saved[0].mappings.map((mapping) => mapping.destination),
        ["FirstName", "LastName", "Description", "Company"]
      );

      await formKit().field("mappings.3.destination").select("Last_Seen__c");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .includesText("Static text (text) cannot map to Last_Seen__c (date)");
      await click("#crm-editor-save");
      assert
        .dom(".form-kit__errors-summary")
        .exists("prevents saving invalid data");
    });
  }
);
