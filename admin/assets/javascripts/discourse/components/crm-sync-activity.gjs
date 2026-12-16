import Component from "@glimmer/component";
import { cached, tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { schedule } from "@ember/runloop";
import { service } from "@ember/service";
import Form from "discourse/components/form";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { longDate } from "discourse/lib/formatter";
import getURL from "discourse/lib/get-url";
import UserChooser from "discourse/select-kit/components/user-chooser";
import { eq, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DLoadMore from "discourse/ui-kit/d-load-more";
import DUserLink from "discourse/ui-kit/d-user-link";
import { i18n } from "discourse-i18n";
import { configurationPageType } from "discourse/plugins/discourse-salesforce/discourse/lib/guided-sync-configurations";
import {
  providerLabel,
  providerOptions,
} from "discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration";
import announceMessage from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-message";

export default class CrmSyncActivity extends Component {
  @service dialog;

  @tracked remoteId = "";
  @tracked resolving = false;
  @tracked result = null;
  @tracked loading = false;
  @tracked selected = null;
  @tracked loadMoreFailed = false;

  filterData = {
    outcome: null,
    provider: null,
    username: null,
    from: null,
    to: null,
  };
  filters = this.filterData;
  appliedFilters = {};
  latestRequestId = 0;

  reason = (attempt) => {
    if (attempt.outcome === "failed") {
      return attempt.failure_reason;
    }
    if (attempt.summary_count) {
      return i18n(`salesforce.activity.reasons.${attempt.reason}`, {
        count: attempt.summary_count,
      });
    }
    const objectKey =
      { contact: "contact", lead: "lead", company: "company" }[
        attempt.object?.toLowerCase()
      ] || "record";
    return i18n(`salesforce.activity.reasons.${attempt.reason}`, {
      object: i18n(`salesforce.activity.objects.${objectKey}`),
    });
  };

  outcomeLabel = (attempt) =>
    i18n(`salesforce.activity.outcomes.${attempt.outcome}`);

  configurationUrl = (attempt) =>
    getURL(
      `/admin/plugins/discourse-salesforce/configurations/${configurationPageType(
        { kind: attempt.configuration.kind, direction: attempt.direction }
      )}/${attempt.configuration.id}/edit`
    );

  usernames = (username) => (username ? [username] : []);

  allowNavigation = () => false;

  @action
  selectUser(field, usernames) {
    field.set(usernames[0] || null);
  }

  get outcomes() {
    return ["success", "failed", "skipped"].map((id) => ({
      id,
      name: i18n(`salesforce.activity.outcomes.${id}`),
    }));
  }

  get attempts() {
    return (this.result ?? this.args.model).attempts;
  }

  @cached
  get showProviderColumn() {
    const { configured_providers: providers } = this.result ?? this.args.model;
    return (
      providers?.length !== 1 ||
      this.attempts.some((attempt) => attempt.provider !== providers[0])
    );
  }

  get nextBefore() {
    return (this.result ?? this.args.model).next_before;
  }

  async load(before) {
    const requestId = ++this.latestRequestId;
    this.loading = true;
    try {
      const filters = before
        ? this.appliedFilters
        : {
            outcome: this.filters.outcome,
            provider: this.filters.provider,
            username: this.filters.username,
            from: this.filters.from || undefined,
            to: this.filters.to || undefined,
            timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
          };
      const result = await ajax("/salesforce/admin/guided-sync/activity.json", {
        data: {
          ...filters,
          before,
        },
      });
      if (requestId !== this.latestRequestId) {
        return;
      }
      this.loadMoreFailed = false;
      this.appliedFilters = filters;
      this.result = {
        ...result,
        attempts: before
          ? [...this.attempts, ...result.attempts]
          : result.attempts,
      };
      if (!before) {
        this.selected = null;
      }
    } catch (error) {
      if (requestId !== this.latestRequestId) {
        return;
      }
      if (before) {
        this.loadMoreFailed = true;
      }
      popupAjaxError(error);
    } finally {
      if (requestId === this.latestRequestId) {
        this.loading = false;
      }
    }
  }

  @action
  async retryPost() {
    try {
      await ajax(
        `/salesforce/admin/guided-sync/activity/${this.selected.id}/retry.json`,
        { type: "POST" }
      );
      await this.load();
    } catch (error) {
      popupAjaxError(error);
    }
  }

  @action
  setRemoteId(event) {
    this.remoteId = event.target.value;
  }

  @action
  adoptRecord() {
    return this.resolve(this.selected.id, { remote_id: this.remoteId.trim() });
  }

  @action
  confirmMissing() {
    const id = this.selected.id;
    this.dialog.confirm({
      message: i18n("salesforce.activity.reconcile_confirm"),
      confirmButtonLabel: "salesforce.activity.reconcile_submit",
      didConfirm: () => this.resolve(id, { confirmed_absent: true }),
    });
  }

  async resolve(id, data) {
    if (this.resolving) {
      return;
    }
    this.resolving = true;
    try {
      const result = await ajax(
        `/salesforce/admin/guided-sync/activity/${id}/reconcile.json`,
        {
          type: "POST",
          contentType: "application/json",
          data: JSON.stringify(data),
        }
      );
      await this.load();
      if (result?.message) {
        this.dialog.alert(result.message);
      }
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.resolving = false;
    }
  }

  @action
  filter(data) {
    this.filters = data;
    return this.load();
  }

  @action
  loadMore() {
    if (!this.nextBefore || this.loading) {
      return;
    }
    return this.load(this.nextBefore);
  }

  @action
  inspect(attempt, event) {
    this.remoteId = "";
    const row = event.target.closest("tr");
    const top = row.getBoundingClientRect().top;
    this.selected = this.selected?.id === attempt.id ? null : attempt;
    schedule("afterRender", () => {
      if (!row.isConnected) {
        return;
      }
      const offset = row.getBoundingClientRect().top - top;
      if (offset) {
        window.scrollBy({ top: offset, behavior: "instant" });
      }
    });
  }

  <template>
    <section class="crm-sync-activity">
      <h2>{{i18n "salesforce.activity.title"}}</h2>
      <Form
        class="crm-sync-activity__filters"
        @data={{this.filterData}}
        @onDirtyCheck={{this.allowNavigation}}
        @onSubmit={{this.filter}}
        as |form data|
      >
        <form.Row as |row|>
          <row.Col @size={{2}}>
            <form.Field
              @format="full"
              @name="outcome"
              @showOptional={{false}}
              @title={{i18n "salesforce.activity.outcome"}}
              @type="select"
              as |field|
            >
              <field.Control
                @nonePlaceholder={{i18n "salesforce.activity.all"}}
                as |select|
              >
                {{#each this.outcomes as |outcome|}}
                  <select.Option
                    @value={{outcome.id}}
                  >{{outcome.name}}</select.Option>
                {{/each}}
              </field.Control>
            </form.Field>
          </row.Col>
          {{#if (or this.showProviderColumn data.provider)}}
            <row.Col @size={{2}}>
              <form.Field
                @format="full"
                @name="provider"
                @showOptional={{false}}
                @title={{i18n "salesforce.activity.provider"}}
                @type="select"
                as |field|
              >
                <field.Control
                  @nonePlaceholder={{i18n "salesforce.activity.all"}}
                  as |select|
                >
                  {{#each (providerOptions) as |provider|}}
                    <select.Option
                      @value={{provider.id}}
                    >{{provider.name}}</select.Option>
                  {{/each}}
                </field.Control>
              </form.Field>
            </row.Col>
          {{/if}}
          <row.Col @size={{3}}>
            <form.Field
              @format="full"
              @name="username"
              @showOptional={{false}}
              @title={{i18n "salesforce.activity.user"}}
              @type="custom"
              as |field|
            >
              <field.Control>
                <UserChooser
                  class="crm-sync-activity__user"
                  @includeStagedUsers={{true}}
                  @onChange={{fn this.selectUser field}}
                  @options={{hash maximum=1 excludeCurrentUser=false}}
                  @value={{this.usernames field.value}}
                />
              </field.Control>
            </form.Field>
          </row.Col>
          <row.Col @size={{2}}>
            <form.Field
              @format="full"
              @name="from"
              @showOptional={{false}}
              @title={{i18n "salesforce.activity.from"}}
              @type="input"
              as |field|
            >
              <field.Control @type="date" />
            </form.Field>
          </row.Col>
          <row.Col @size={{2}}>
            <form.Field
              @format="full"
              @name="to"
              @showOptional={{false}}
              @title={{i18n "salesforce.activity.to"}}
              @type="input"
              as |field|
            >
              <field.Control @type="date" />
            </form.Field>
          </row.Col>
          <row.Col @size={{1}}>
            <form.Submit
              class="crm-sync-activity__filter-button"
              @label="salesforce.activity.filter"
            />
          </row.Col>
        </form.Row>
      </Form>
      <table class="d-table crm-sync-activity__table">
        <thead class="d-table__header">
          <tr class="d-table__row">
            <th class="d-table__header-cell" scope="col">{{i18n
                "salesforce.activity.subject"
              }}</th>
            {{#if this.showProviderColumn}}
              <th class="d-table__header-cell" scope="col">{{i18n
                  "salesforce.activity.provider"
                }}</th>
            {{/if}}
            <th class="d-table__header-cell" scope="col">{{i18n
                "salesforce.activity.direction"
              }}</th>
            <th class="d-table__header-cell" scope="col">{{i18n
                "salesforce.activity.time"
              }}</th>
            <th class="d-table__header-cell" scope="col">{{i18n
                "salesforce.activity.outcome"
              }}</th>
          </tr>
        </thead>
        <tbody class="d-table__body">
          {{#each this.attempts key="id" as |attempt|}}
            <tr class="d-table__row crm-sync-activity__attempt">
              <td class="d-table__cell --overview">{{#if attempt.post_url}}<a
                    href={{attempt.post_url}}
                  >{{attempt.post_label}}</a>{{else if
                  attempt.username
                }}<DUserLink
                    @username={{attempt.username}}
                  >{{attempt.username}}</DUserLink>{{else if
                  attempt.summary_count
                }}
                  {{#if attempt.configuration}}
                    <a
                      href={{this.configurationUrl attempt}}
                    >{{attempt.configuration.name}}</a>
                  {{else}}
                    {{i18n "salesforce.activity.deleted_configuration"}}
                  {{/if}}
                {{else if attempt.user_id}}{{i18n
                    "salesforce.activity.deleted_user"
                  }}{{else}}{{i18n
                    "salesforce.activity.configuration_wide"
                  }}{{/if}}</td>
              {{#if this.showProviderColumn}}
                <td class="d-table__cell --detail">
                  <span class="d-table__mobile-label">{{i18n
                      "salesforce.activity.provider"
                    }}</span>
                  <span>{{providerLabel attempt.provider}}</span></td>
              {{/if}}
              <td class="d-table__cell --detail crm-sync-activity__direction">
                <span class="d-table__mobile-label">{{i18n
                    "salesforce.activity.direction"
                  }}</span>

                {{#if (eq attempt.direction "inbound")}}
                  <span
                    title={{i18n "salesforce.activity.pull_description"}}
                  ><span aria-hidden="true">↓</span>
                    {{i18n "salesforce.activity.pull"}}</span>
                {{else if (eq attempt.direction "outbound")}}
                  <span
                    title={{i18n "salesforce.activity.push_description"}}
                  ><span aria-hidden="true">↑</span>
                    {{i18n "salesforce.activity.push"}}</span>
                {{/if}}
              </td>
              <td class="d-table__cell --detail">
                <span class="d-table__mobile-label">{{i18n
                    "salesforce.activity.time"
                  }}</span>
                <time datetime={{attempt.created_at}}>{{longDate
                    attempt.created_at
                  }}</time></td>
              <td class="d-table__cell --detail">
                <span class="d-table__mobile-label">{{i18n
                    "salesforce.activity.outcome"
                  }}</span>
                <div>
                  <span
                    class="crm-sync-activity__outcome"
                    data-outcome={{attempt.outcome}}
                  >{{this.outcomeLabel attempt}}</span>
                  {{#if
                    (or
                      (eq attempt.outcome "success")
                      (eq attempt.reason "skipped_waiting_for_contact")
                      (eq attempt.reason "skipped_waiting_for_hubspot_contact")
                      (eq attempt.reason "skipped_waiting_for_email")
                    )
                  }}
                    <div class="crm-sync-activity__reason">{{this.reason
                        attempt
                      }}</div>
                  {{/if}}
                  {{#unless (eq attempt.outcome "success")}}
                    <DButton
                      class="btn-transparent btn-small crm-sync-activity__info"
                      aria-label={{i18n "salesforce.activity.details"}}
                      aria-expanded={{if
                        (eq this.selected.id attempt.id)
                        "true"
                        "false"
                      }}
                      aria-controls="crm-sync-details-{{attempt.id}}"
                      @action={{this.inspect}}
                      @actionParam={{attempt}}
                      @forwardEvent={{true}}
                      @icon="circle-info"
                      @title="salesforce.activity.details"
                    />
                  {{/unless}}
                </div>
              </td>
            </tr>
            {{#if (eq this.selected.id attempt.id)}}
              <tr
                class="d-table__row"
                id="crm-sync-details-{{attempt.id}}"
                {{announceMessage (this.reason this.selected)}}
              >
                <td
                  class="d-table__cell crm-sync-activity__details"
                  data-outcome={{this.selected.outcome}}
                  colspan={{if this.showProviderColumn 5 4}}
                >
                  <p>{{#if (eq this.selected.outcome "failed")}}{{i18n
                        "salesforce.activity.error"
                      }}:
                    {{/if}}{{this.reason this.selected}}</p>
                  {{#if this.selected.synced_later}}
                    <p>{{i18n "salesforce.activity.synced_later"}}</p>
                  {{else if this.selected.retryable_post}}
                    <DButton
                      @action={{this.retryPost}}
                      @label="salesforce.activity.retry_post"
                    />
                  {{/if}}
                  {{#if
                    (or
                      this.selected.can_reconcile_case_write
                      this.selected.can_reconcile_ticket_write
                    )
                  }}
                    <label for="crm-reconcile-id">{{i18n
                        "salesforce.activity.reconcile_id"
                      }}</label>
                    <input
                      type="text"
                      id="crm-reconcile-id"
                      value={{this.remoteId}}
                      {{on "input" this.setRemoteId}}
                    />
                    <DButton
                      data-test-adopt-record
                      @action={{this.adoptRecord}}
                      @disabled={{or this.resolving (eq this.remoteId "")}}
                      @label="salesforce.activity.reconcile_adopt"
                    />
                    <DButton
                      data-test-confirm-missing
                      @action={{this.confirmMissing}}
                      @disabled={{this.resolving}}
                      @label="salesforce.activity.reconcile_absent"
                    />
                  {{/if}}
                  {{#if this.selected.rejected_email}}
                    <p>
                      {{i18n "salesforce.activity.rejected_email"}}:
                      {{this.selected.rejected_email}}
                    </p>
                  {{/if}}
                  <p class="crm-sync-activity__configuration">
                    {{#if this.selected.configuration}}
                      {{i18n "salesforce.activity.configuration"}}:
                      <a
                        href={{this.configurationUrl this.selected}}
                      >{{this.selected.configuration.name}}</a>
                    {{else}}
                      {{i18n "salesforce.activity.deleted_configuration"}}
                    {{/if}}
                  </p>
                </td>
              </tr>
            {{/if}}
          {{else}}
            <tr class="d-table__row"><td
                class="d-table__cell"
                colspan={{if this.showProviderColumn 5 4}}
              >{{i18n "salesforce.activity.empty"}}</td></tr>
          {{/each}}
        </tbody>
      </table>
      {{#if this.loading}}
        {{#let (i18n "loading") as |message|}}
          <p {{announceMessage message}}>{{message}}</p>
        {{/let}}
      {{/if}}
      {{#if this.nextBefore}}
        {{#if this.loadMoreFailed}}
          <DButton
            class="crm-sync-activity__retry"
            @action={{this.loadMore}}
            @label="salesforce.activity.retry"
          />
        {{else}}
          <DLoadMore
            class="crm-sync-activity__load-more"
            @action={{this.loadMore}}
            @isLoading={{this.loading}}
            @rootMargin="200px"
          />
        {{/if}}
      {{/if}}

    </section>
  </template>
}
