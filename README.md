## Discourse Salesforce Plugin

For more information, please see: https://meta.discourse.org/t/discourse-salesforce/218267

### Updating existing Salesforce users

When a Discourse user is created, the plugin links them to an existing Salesforce Contact or Lead
with the same email address. By default, it does not update the Salesforce record. Enable the
`salesforce_contact_sync_mode` site setting to choose how existing Contact fields selected in
`salesforce_contact_sync_fields` are synchronized. `Description` is selected by default and is set
to the Discourse profile URL:

- `link_only` only links the matching record and does not update it.
- `fill_blank` populates selected fields only when they are empty in Salesforce.
- `overwrite` replaces selected Salesforce field values with values from Discourse.
- `Email` is only used to find the record and is not included in the default update payload.

Lead lookups, creation, conversion sync, feed items, and association cleanup are controlled by
`salesforce_leads_enabled`, which defaults to `true` to preserve existing behavior.

For Contact-only integrations or Salesforce organizations where the integration user cannot
access Leads, disable `salesforce_leads_enabled`. Existing Lead links are retained and Contact
operations continue. Lead enablement is independent of Leads group membership and
`salesforce_lead_source`; leaving the source blank only omits `LeadSource` from payloads.

Leads are linked but never updated. If multiple Contacts have the same email, the plugin skips
linking and updating the ambiguous records when `fill_blank` or `overwrite` is selected.

### Recovering a missing Lead

If Salesforce confirms that a linked Lead was deleted, guided push checks for existing
Leads and Contacts by email before creating a replacement. If Salesforce cannot confirm
deletion, check the Lead in the connected organization as a Salesforce administrator.
Once you verify the old link is stale, a Discourse admin can open the author’s post menu,
choose **Unlink Lead**, confirm the displayed ID, and rerun the push.

### Unlinking contacts

Staff allowed by `salesforce_contact_unlink_allowed_groups` can choose **Unlink Contact**
in the post admin menu when the post author has a linked Contact. **Create Contact** appears
instead when the author has no linked Contact. The setting defaults to empty, which disables
contact unlinking for everyone, including admins. Select Admins, Moderators, or both
independently of the case unlink setting. Staff must also be able to see the topic.
Confirmation removes the local association and its
matching guided-sync link for the connected Salesforce account. The Salesforce record is retained.
Automatic synchronization may link the user again; unlinking does not opt the user out of sync.

### Creating and syncing cases

For Salesforce, enable **Create a Salesforce Contact if needed** in **Send topics to CRM**
to show **Convert a matching Lead to a Contact if needed**. Conversion is off by default.
The integration uses an existing Contact link first. Without a link, automatic Contact matching and creation
wait for the author to verify their email address. Verification resumes waiting topics
even without a refresh schedule. If no Contact matches, Discourse can convert a single
unconverted Lead with the same email address. Multiple matches stop the sync for review. Salesforce may
create an Account during conversion and the integration requests no Opportunity.
Salesforce’s conversion API requires Create and Edit access to Opportunities even when no
Opportunity is requested. Sync activity records the conversion separately from Case creation.

If Salesforce rejects Case creation because a referenced record was deleted, Discourse checks
the linked Contact. When Salesforce confirms the Contact was deleted without being merged,
Discourse unlinks it and follows the configuration’s Contact setting again. If deletion
cannot be confirmed, Discourse keeps the link for an administrator to review.

Only admins can create and manually sync Salesforce cases by default. Enable
`salesforce_allow_moderators_to_create_cases` to allow moderators to perform these actions
for topics they can see. Both actions use the site's Salesforce integration credentials.
This setting does not affect automatic case synchronization through
`salesforce_automatic_case_sync_tags` or grant access to Salesforce configuration or manual
Contact/Lead creation.

If a guided sync reports that Salesforce may have saved a Case or reply, open the failed
entry in **Sync activity**. Check Salesforce for the Discourse post link. If the record
exists, enter its Salesforce ID and select **Link existing record**. If you have confirmed
the record is missing, select **Retry if the record is missing** and confirm the retry.
Unconfirmed writes remain in Sync activity until resolved, even after the retention period.

For legacy sync, run `bin/rake 'salesforce:reconcile_case_write[POST_ID,SALESFORCE_ID]'`
to link an existing record. After verifying the write is missing in the connected Salesforce
organization, use `confirmed_absent` in place of the Salesforce ID, then use the topic’s Case action to retry a missing Case. Missing replies are retried automatically.

### Unlinking cases

`salesforce_case_unlink_allowed_groups` controls who can unlink cases. It defaults
to empty, which disables unlinking for everyone, including admins. The fixed list offers only Admins and
Moderators; select either or both to grant access. They must also be able to see the topic.

Open the topic’s **wrench** menu and choose **Unlink Case** beside **Sync Case** to remove the
Discourse case and comment links after confirmation. The case and its comments remain in Salesforce. Unlinking
only changes local data and works even when Salesforce credentials are unavailable.

Resolve unconfirmed replies before unlinking a Case. For a deleted reply, use
`bin/rake 'salesforce:reconcile_case_write[POST_ID,SALESFORCE_ID]'` with the matching
Case comment ID. Use `confirmed_absent` only after checking that Salesforce did not
save the comment. The task leaves the reply deleted and does not resend it.

Unlinking removes the Case tag, enabled status tags, legacy automatic sync tags, and
the active owning configuration’s trigger tags from the topic. Already queued
automatic sync jobs skip creating a case once its trigger tags and local association are gone.
Other tags and the Discourse topic remain. This action is separate from create/sync permissions.

### Reconnecting Salesforce

After connecting Discourse to a different Salesforce organization or refreshing a sandbox, run
`bin/rake salesforce:prune_dead_associations`. The task removes local Contact, Lead, Case, and Case
Comment references that the connected integration user cannot resolve. Assign the integration
user full record-level read access to Contact, Lead, and Case records before running it.

Pruning the last Case link for a topic also removes its Salesforce sync configuration
and account links. The task does not send topics to the new organization. To include
them, save a matching configuration with **Include existing topics** selected.
The task skips topics with pending writes. Resolve those writes in the original
organization before running the task again.

When `salesforce_leads_enabled` is disabled, the task skips Lead reporting and cleanup, retaining
existing Lead links. Pruning stale Lead links preserves Leads group membership. Contact group
memberships are still removed when their Contact links are pruned. Guided sync links are also
checked, including links without a legacy user custom field. Removing a dead guided association
clears its configuration fingerprints for the connected account and object, including when
`salesforce_enabled` is disabled; links in other accounts and converted-Lead markers are preserved.
`DRY_RUN=1` reports the same legacy and guided
user links that cleanup checks, without deleting links or fingerprints. If a user has multiple
legacy ID rows, each ID is checked; live rows and their Contact group membership are preserved.

### Experimental configurations: send users to CRM

Guided sync only creates or updates CRM records for users whose current email address
passes Discourse's email-verification check. Active accounts with an unconfirmed address are skipped;
confirming the address queues a sync for their selected groups, including manual configurations.

Enable `salesforce_enabled` and opt into `enable_guided_sync_configuration` under
Admin → Upcoming changes. Configure the existing JWT API credentials, then open
`/admin/plugins/discourse-salesforce/configurations`.

Choose **Send users to CRM** to create or update Salesforce leads/contacts or HubSpot contacts using
Discourse user data. New configuration names reflect the selected group and destination object, such as
**Send support-team as contacts** or **Send groups as leads** for multiple groups. You can
set a custom name from the configuration heading. Generated names continue to follow group
changes when editing a saved configuration; custom names stay unchanged. These configurations send data
from Discourse to the selected CRM; they do not import CRM fields into Discourse user profiles.
Saving validates the fields against the selected CRM and activates updates for members of any selected
group. New configurations with existing-member sending enabled use **Save and send**; otherwise,
the action is **Save configuration**.

- Backfill queues existing group members on first activation, when enabled again, or
  when changing the selected groups. It queues one batch job per 100 eligible users. Scheduled refreshes use the same path.
- Group joins and profile changes always enqueue sync for active configurations. Jobs re-read the configuration and membership before executing. Inactive,
  staged, anonymous, suspended, and system users are excluded. Group counters and
  backfill batches use the same eligibility rules; groups with no eligible members show zero.
- Scheduled refreshes run hourly, daily at 02:00 UTC, or Mondays at 02:00 UTC through
  the hourly scheduler. Manual disables scheduled refresh. Sidekiq must be running.
- Disabling the experimental flag or deleting a configuration stops pending/future
  configuration jobs. An already-running HTTP request may finish. Salesforce records
  and stable record links are never deleted.

`DiscourseCrm::ConfigurationScheduler` dispatches through each provider’s flow definition.
Salesforce pushes use `Jobs::SyncSalesforceUser`; HubSpot pushes use
`Jobs::Hubspot::PushUser`, and pulls of either CRM use `Jobs::DiscourseCrm::PullUser`. Salesforce reuses its API client,
Person email lookup, and Lead/Contact definitions.
There is no Workflows dependency. The group picker uses the optional core `DMultiSelect`
footer slot for group creation.

Choose **Send topics to CRM** to send topics as Salesforce cases by category, tag, or both.
If both providers are available, select Salesforce.
Select **Include existing topics** to backfill matching topics. New replies sync as Case
comments. An optional schedule checks Case status and retries missing replies.

Email is matched within the selected object. Multiple matches fail without writing.
Successful matching/creation retains an object/user link in the `crm_record_links` table,
pinned to the Salesforce instance, so email changes do not create a second record. Email is sent only
on creation. Confirmed deleted, unconverted Leads can be recreated; missing or
inaccessible records without confirmed deletion remain errors. Converted Leads are
reconciled to their Contact and skipped by Lead configurations. A local distributed mutex serializes writes per user.
A remote create followed by a local failure is reconciled by email on retry; exact
once-only creation cannot be guaranteed against concurrent external writers.

Each mapping preserves nonempty Salesforce values or overwrites them as selected.
Empty Discourse values never clear a Salesforce field. New records use Discourse values.
Names use the existing plugin splitting rules, including a last-name fallback for
single-word names. Blank names fall back to the username. Legacy and configured Lead conversion
reconciliation preserve conflicting existing Lead or Contact associations. New Lead configurations map editable static text `Unknown` to Company.
LeadSource can be mapped to optional static text. Administrators must
map values accepted by their org's picklists and validation rules; Salesforce rejects
invalid payloads and the job records the failure. No implicit AccountId lookup occurs.
Admin user fields are available as mapping sources.

All-time posts use UserStat; 30-day posts count nondeleted regular posts on regular
topics; group membership includes the user's group names. Last seen uses last_seen_at.
Custom field mappings target real Salesforce field API names and are validated on save
and execution. Unsupported types and duplicate destinations are rejected server-side.

API and temporary connection failures retain five retries. Invalid mappings and ambiguous
email matches are recorded without automatic retries. The list shows an error indicator when sending fails. Error class, affected user ID, and timestamps are
stored in `configuration_status:<id>`; background job failures are inspectable in
Sidekiq. This is a last-error summary, not a full per-user run history. A successful
retry for that user clears the error. Mapping changes require saving the configuration;
queued jobs always use the latest saved mappings.

The Configurations tab clears selection and returns to the list. Successful saves
return there with a toast. Configuration forms keep stable FormKit data to preserve focus.

Use **Add field**, then choose **Static text** as a mapping source to send a constant string, such as `Discourse`
to `LeadSource`. Static values must contain 1–1,000 characters and use the same
keep/overwrite rules as other mappings. Choose Discourse under **Keep value from**
to replace an existing Salesforce value.

Admin user fields are listed under **User fields**. Other user custom fields are never offered, since they can hold data Discourse keeps private.

When Salesforce confirms a linked Lead was deleted (and not converted), sync matches
by email again and creates a replacement if no active match exists. Missing or
inaccessible records without confirmed deletion remain errors.

### Batch syncing

`Jobs::SyncSalesforceUserBatch` uses `Salesforce::ConfiguredUserBatchSync` for backfills
and scheduled refreshes. Execution shares writable-field metadata cached for two hours per
connection and Salesforce object. Explicit saves and **Refresh field list** replace that cache
with fresh metadata. Each batch queries records
in groups of 25 (following Salesforce query pagination), and sends separate create
and update requests to the sObject Collections endpoint with `allOrNone: false`.
Unchanged records require no write. Each successful result saves its stable record link.

Per-user creation locks are acquired in ID order and shared with individual sync jobs.
Ambiguous matches, missing links, and failed collection entries fall back to individual
jobs, preserving deleted-Lead recovery and the existing retry limit. Write timeouts, connection failures, server errors, and malformed collection responses
queue individual ID/email reconciliation for the affected write entries. Already completed
entries are not requeued. Lookup failures and rejected writes (including authentication,
permission, and rate-limit errors) retain batch-level retries. Group joins
and profile changes continue to use individual REST requests. This uses synchronous
sObject Collections, not the asynchronous Bulk API 2.0.

### Stored activity and custom user fields

Activity mappings include posts created and read, likes given/received, and first/last
seen dates. Posts created, posts read, and likes given also have 30-day variants.
Posts read uses daily UserVisit totals for today and the preceding 29 calendar days.
Likes given counts like activity on non-deleted regular topics and posts in the past
30 days, excluding private messages. First/last seen describe activity, not login events.

Configured UserField definitions are discovered when loading or refreshing the field list.
Mappings use stable user_field_ID identifiers so renaming a field preserves the mapping;
deleting a field makes it invalid on the next validation. Text and dropdown fields map to
text, confirmation fields to Salesforce booleans, and date fields to date/datetime destinations.
Multi-select values are joined with semicolons for Salesforce multipicklists and commas for
other text fields. Missing values do not clear Salesforce fields. False and zero are preserved.

Batch jobs load only selected UserStat columns and configured custom-field values for all users
together. Batch and single-user jobs use the same value conversion.

Bio and Website are optional text sources from UserProfile. Bio uses the stored raw text
(including Markdown), not rendered HTML. Blank profile values do not clear Salesforce fields.
Selected profile columns are loaded once per batch. The Discourse source picker supports
search by label and groups sources into User details, Activity, User fields, and Custom values.

Sync configurations can select multiple groups. Membership uses the union of those groups;
backfill and scheduled batches deduplicate users before paging. A user remains eligible until
they leave every selected group. Configurations retain group IDs, so renaming a group updates
its displayed name without changing the synchronization scope. The group picker loads matching
groups from a lightweight endpoint when searching. Its “Create a group” footer action opens a
small modal using the core group endpoint and selects the new group without leaving the
configuration page. Groups are invite-only, with group-owner visibility for both the group and
its member list.
Mentions, messages, and assignment levels are set to nobody. Membership requests and public
joining/leaving are disabled. Groups remain available if the sync setup is canceled;
membership is managed from Groups.

Configurations for a different Salesforce instance are excluded from events and scheduled
sending. The list asks the administrator to configure and save them again. Explicitly saving
for the new connection resets the schedule and queues backfill when enabled.

Group joins and profile changes always trigger sending for active configurations.
Backfill and the activity refresh schedule remain optional.
After a successful individual sync, a digest of mapped values and mapping settings lets
unchanged profile-change jobs return before contacting Salesforce. Scheduled and group-join
syncs still check Salesforce. Failed attempts never advance the digest, so retries remain valid.

The configuration editor is a single page: group/object selection, sending behavior, and field
mapping. Salesforce metadata loads on entry and when the target object changes. Save remains available while editing. FormKit validates required fields and Salesforce
mapping rules when submitted, showing inline errors and an error summary before saving.

New Lead configurations explicitly map static text `Unknown` to Salesforce `Company`,
preserving non-empty Salesforce values by default. Admins can edit the text or select any
compatible source, including a configured custom user field named Company. Contacts do not
receive this default mapping. Company values from Discourse are selected through the corresponding
configured custom user field.

### Provider boundaries

Shared infrastructure lives under `DiscourseCrm`: configurations and scheduling, user eligibility, field mappings, source data, record links,
sync state, configuration endpoints/serialization, and connection diagnostics. Both CRM
providers depend on this namespace. `Salesforce` owns Salesforce authentication, objects,
matching, bulk writes, and Lead conversion; `Hubspot` owns its API, errors, and contact sync.

Existing `/salesforce/admin/guided-sync` URLs, plugin admin URLs, `crm_*` tables, and
`sync_salesforce_*` job names are retained for compatibility with clients and queued jobs.

Configurations persist an explicit `provider` identity.
Configuration jobs dispatch to the selected provider. Authentication, object requirements,
matching and API batching remain provider-specific. Salesforce uses its bulk API; HubSpot
backfills process contacts sequentially with resumable batches.

`UserSyncSources` loads Discourse values independently of destination field names and
formats. It batches profile, statistics, custom field, group membership and recent post
queries. CRM payload conversion lives in `FieldMapping`,
which belongs to sync execution rather than the source loader.

`RecordLink` rows scope a remote ID by provider, account, object, direction and Discourse user.
Outbound links are unique per user within a provider/account/object; inbound links allow
multiple remote IDs. An index on the remote ID supports reverse lookups. Salesforce
uses its instance URL as the account identity. Configurations, their group scopes
and per-user sync state (fingerprint and last error) live in the `crm_sync_configurations`,
`crm_sync_configuration_groups` and `crm_sync_states` tables, named generically so another
CRM provider can share them. User custom fields remain compatibility fields for legacy
Salesforce features, not the provider-independent link store.

Reconciliation updates configured Contact links after merges and replaces converted Lead
links with a conversion marker. Configured Lead syncs skip converted users instead of retrying
an impossible update or creating a replacement Lead. Contact links retain the converted Lead
ID as provenance. HubSpot reuses the Discourse source loader, normalized field mappings, group scheduler,
and provider-scoped record links while keeping contact API behavior separate.

`ConfigurationScheduler` owns event-triggered enqueueing, activation backfills and periodic
refresh scheduling. `SyncConfiguration` retains validation and persistence. Scheduling
continues to use the existing timestamps and locks, so extracting it does not reset due dates.

`FieldMapping` validates mappings and evaluates payloads for both providers, including
source/destination type compatibility, static values, ownership rules, writable fields,
and type conversion. Each provider supplies its fixed email field and required mappings.
`UserSyncSources` builds source fingerprints from the loaded values and provider-supplied
connection/mapping context, preserving the existing stored fingerprints.

Reconciliation reloads user custom fields under the same per-user lock as sync jobs, then
updates the legacy ID and configured link within one database transaction. A failed link
write rolls back the legacy update, and stale responses cannot overwrite a newer legacy ID.

Configuration endpoints return translated authentication, permission, request-limit,
temporary-connection or unexpected-response errors. Diagnostic logs include the operation,
category and HTTP status, excluding upstream bodies, credentials and request headers.

### Provider and flow contract

A plugin can register its provider in `after_initialize` with
`DiscourseCrm::ProviderRegistry.register("example", "Example::SyncProvider", enabled_setting: :example_enabled)`.
Use the same key in an initializer that runs before `admin-salesforce-configuration`.
Import `registerSyncProvider` from
`discourse/plugins/discourse-salesforce/discourse/lib/sync-configuration` and call
`registerSyncProvider("example", definition)`. A pull-only definition supplies
`name`, `enabledSetting`, `icon`, `emailField`, and `pull` as in the built-in providers.
Every inbound flow that uses the shared `/salesforce/admin/guided-sync/providers/:provider/pull-fields.json`
endpoint, including company flows, must implement the class method `pull_fields(object, refresh:)`.
The endpoint passes the requested object name and a boolean that is true when the request
includes `refresh=true`. Return an array of field definitions, for example
`[{ name: "domain", label: "Domain", source_type: "text" }]`. The response contains this
array as `fields` along with the available Discourse `destinations`.

For outbound topic sync, register a flow derived from `DiscourseCrm::OutboundTopicsFlow`.
It handles tag matching, enrollment, paginated backfill, scheduled refresh, and post retries.
The provider supplies its object names, topic custom field names for the account and configuration,
delivery jobs for topics and replies, and how to identify linked and pending topics.
Delivery jobs own remote IDs and duplicate prevention. Each provider has its own enrollment,
so two providers can sync the same topic independently. Salesforce uses its existing Case links.

On the client, register `topics[object]` with the permission-check URL and editor labels,
as in the Salesforce provider definition. The editor checks the selected provider on entry,
on provider changes, and when the Contact creation option changes. The provider validates
permissions again when saving the configuration.

For metadata requests, the endpoint returns HTTP 502 with `errors` and `error_type` when
the flow raises `Faraday::Error`, `OpenSSL::PKey::RSAError`, or either built-in provider's
`InvalidCredentials` or `InvalidApiResponse` exception (including subclasses).
If the provider knows how an admin can fix a permission error, its flow or metadata
controller can raise `DiscourseCrm::PermissionError`. For example:

```ruby
raise DiscourseCrm::PermissionError.new(
  I18n.t("example.access.denied"),
  guidance: I18n.t("example.access.grant_read"),
  requirements: [{ text: "people.read", code: true }],
)
```

Both editors show the message, guidance, and a **Check access again** button. The
requirements list is optional. Use translated text for instructions and `code: true`
for literal identifiers. Controllers that use `DiscourseCrm::GuidedSyncEndpoint`
return this response automatically.

An unrelated custom exception propagates as a server error. If an extension wraps a
Faraday connection failure in its own exception, let the original Faraday error propagate
from `pull_fields` to get the standard temporary-error response.

Each backend provider
supplies `key`, `account`, `enabled?`, `credentials?`, `flows`, and `flow(direction, kind)`.
The account identifies the remote connection; active configurations must match the current
account. `flow` returns the matching definition, or `nil` for an unsupported combination.

Each flow supplies `direction`, `kind`, `objects`, `requires_groups?`, and `validate_mappings!(configuration)`, plus `configuration_job` and
`user_job` classes (`user_job` is `nil` when user changes start no pull).
Outbound user flows also supply `batch_job`. Configuration jobs receive `configuration_id`
and `reason`; user jobs additionally receive `user_id`, and batch jobs receive `user_ids`.
The shared outbound configuration job pages eligible group members and dispatches batches.
Inbound flows own their configuration jobs because their remote pagination differs.
Inbound user flows that use the shared per-user pull job also supply an `importer` that turns API records into
`DiscourseCrm::RecordImport` entries, and `stops_pull?(error)` for errors a retry cannot fix.
They may define `source_fields` when one mapping source reads several CRM fields,
`records_removed(configuration)` to clean up data that depended on removed records, and
`removed(configuration)` to clean up when a configuration is deleted.
Execution must recheck configuration availability, connection identity, and user eligibility.
Provider dispatch behavior is covered by `spec/models/discourse_crm/provider_contract_spec.rb`.

Outbound providers adapt remote metadata to the `FieldMapping` field schema: string keys
`name`, `type`, `createable`, and `updateable`. Editors also use `label` and `custom`.
Types use the vocabulary in `FieldMapping.field_type`, including `boolean`, numeric types,
`date`/`datetime`, and text types such as `picklist`/`multipicklist`. Providers own any extra
constraints, such as allowed option values, and supply their email field and required mappings.
Frontend defaults and metadata endpoints live in each provider's `sync-provider.js` definition.

Both outbound implementations use `SyncState#synced?` to skip unchanged profile events.
A matching fingerprint permits skipping only when there is no recorded error. A failed
scheduled refresh must therefore be retried on the next profile event even if the mapped
values have not changed. Scheduled and group-join runs still check the remote record.

### HubSpot guided sync

The Configurations tab supports **Send users to CRM** with Salesforce Leads, Salesforce
Contacts, and HubSpot Contacts. A target appears only when its provider is enabled and has
credentials. Salesforce uses its existing JWT settings; HubSpot requires `hubspot_enabled`,
`hubspot_portal_id` (Hub ID), and `hubspot_access_token`. These HubSpot settings are hidden
and can be set in the Rails console. Enable the experimental
`enable_guided_sync_configuration` setting to use the guide. HubSpot can run with
`salesforce_enabled` disabled.

Use a HubSpot service key or existing private app token with `crm.objects.contacts.read`
and `crm.objects.contacts.write`. Contact properties are loaded from the HubSpot API and
read-only/calculated properties are excluded. New HubSpot guides map first and last names;
email is the fixed matching field. Choosing a different provider resets mappings to that
provider’s defaults. The provider and object cannot change after saving.

HubSpot uses the same group eligibility, email-verification checks, ownership policies,
backfill and refresh schedules as Salesforce. HubSpot backfill batches process contacts sequentially. Contacts are matched by email, then linked by provider, Hub ID, object and
Discourse user. Later email changes retain the existing link and do not overwrite the CRM
email. If a linked contact returns 404, sync checks the same ID with `archived=true`.
A confirmed archived contact clears its stale link and fingerprints across guides for that
Hub ID, then sync matches the user's current verified email or creates a replacement.
If neither lookup finds the linked contact, sync can relink an existing contact with the
user's verified email. Otherwise it keeps the link and reports recovery instructions without
creating a new contact. Changing the Hub ID stops old configurations until they are
explicitly saved for the new connection.

#### Send topics as HubSpot tickets

Grant the integration `crm.objects.tickets.read`, `crm.objects.tickets.write`, and
`crm.objects.contacts.write`. The legacy `tickets` scope also covers both ticket permissions.

Choose **Send topics to CRM**. If both providers are available, select HubSpot.
Select categories, tags, or both.
When you select both, a topic must match at least one category and one tag.
Use **Include existing topics** to backfill matching topics.

Discourse waits for a linked HubSpot contact for the topic author. To look up the
author by verified email and create a contact if none exists, enable **Find or create
a HubSpot contact if needed**. This option also requires `crm.objects.contacts.read`.
With contact read access, Discourse checks the linked contact before creating a ticket.
If the contact is missing and the option is enabled, Discourse looks for a verified
email match. It creates a replacement only after confirming the old contact was archived.

Discourse creates a ticket from the topic title and first post. It uses the first open
stage in the first pipeline in HubSpot’s display order. Regular replies become notes.
Each ticket and note links back to the corresponding Discourse post.

Staff can see the linked ticket and its current pipeline stage below the first post.
Admins can open the topic wrench menu and choose **Sync HubSpot ticket** to refresh
the status and queue unsent replies. Scheduled runs also check ticket status and
retry topics and replies that haven’t synced. Closing a ticket in HubSpot does not
close the Discourse topic.

If HubSpot doesn’t confirm whether it saved a ticket or note, check HubSpot for the
Discourse post link. If you find the record, enter its ID in **Sync activity** and
select **Link existing record**. If you’ve confirmed the record is missing, select
**Retry if the record is missing** and then **Confirm and retry**.

If HubSpot cannot find a linked ticket, Discourse pauses reply sync. Restore the
ticket in HubSpot and select **Sync HubSpot ticket** to resume. If you want a
replacement, resolve any unconfirmed notes in **Sync activity** first. An admin can
then select **Unlink HubSpot ticket** from the topic menu. Discourse checks
HubSpot again before removing the local ticket and note links. It does not
delete records in HubSpot. The next sync can create a new ticket and send
all eligible replies again as notes.

#### HubSpot connection and rate limits

HubSpot clients verify the access token’s Hub ID before making CRM requests. Verified
identity is cached by token; changing the token forces verification again, and a mismatch
with `hubspot_portal_id` stops synchronization. Each client retains its original token/account.

HubSpot requests share a Redis limiter per app/account across workers and multisite databases,
allowing 90 CRM requests per 10 seconds. Upstream 429 responses share a cooldown and honor
numeric Retry-After values (10 seconds by default). Throttled jobs defer without consuming
normal failure retries. Daily quota errors stop automatic retries and remain visible until
a successful sync after the quota resets; scheduled syncs can resume on a later run, and
outbound configurations can be saved to retry affected users. HubSpot backfills process users in sequence and resume the unprocessed
portion after throttling. Successful syncs clear stale batch errors while remaining user
failures stay visible. Transient failures retry independently; deterministic API, authentication,
and option-validation failures do not consume automatic retries. Authentication failures stop
the batch and retain only the current and remaining users for recovery. After correcting
credentials or mappings, restoring permissions, or resolving a missing contact, save the
configuration to retry failed users who still
belong to its groups. This also works for manual schedules and users without contact links.
Batch failures retain the affected user IDs so recovery cannot export unrelated group members,
even when backfill is disabled.
Expected email-lookup 404s are quiet. Numeric and boolean comparisons account for HubSpot’s
string responses.

HubSpot enumeration values are checked against property options before writes. A rejected
value triggers one metadata refresh before it is considered invalid. Static mapping errors
are reported as validation errors when saving, with the affected property name. Multiple
checkbox values preserve a leading semicolon's append semantics; empty internal option
segments are rejected.

### Shared push and pull infrastructure

Each provider declares its supported flows in `Salesforce::SyncProvider` or
`Hubspot::SyncProvider`. Both providers support inbound and outbound users and outbound topics.
Configuration validation and scheduling use those flow definitions.
`Jobs::DiscourseCrm::SyncOutboundConfiguration` traverses eligible group members for
both push providers, then enqueues the provider’s batch job. HubSpot import jobs remain
under `Jobs::Hubspot`. Existing Salesforce job names remain available for queued work.

HubSpot user and company editors load metadata from `/salesforce/admin/hubspot/properties.json`,
passing an `object` of `contact` or `company`. For contacts the endpoint returns readable
properties, writable fields, and Discourse sources; for companies it returns readable
properties. Both responses include warnings for missing token scopes. Both views derive from one cached HubSpot property response per object,
keyed by database, portal, and token. Refreshing either editor refreshes that catalogue. Metadata is fetched synchronously through `Hubspot::Api`;
there is no separate metadata job or duplicate push metadata endpoint.

HubSpot uses the canonical object name `contact` in both directions. Inbound links can
match multiple contacts per user; outbound links select one stable contact. The database
keeps those directions separate, so an import cannot replace or remove the contact used
for a push. Imported properties remain in `crm_records`; they do not change user profiles.

Pulls match CRM records by email to active users and to staged users, so people who only
write in by email get their records, segments, and flair. A staged user is pulled when
created. Inactive users who are not staged, and suspended, anonymous, and system users, are
not matched. Pushes never send staged users.

The configuration list, outbound editor, mapping controls, and group controls are shared
`crm-*` components. The inbound HubSpot editor retains its property-selection UI, with
both editors using the shared configuration heading.
