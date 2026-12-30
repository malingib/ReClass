# Tenant and Domain Integration Contracts

**Status:** Target contract for the eShule multi-tenant rollout  
**Decision:** One shared Supabase project; tenant ownership and domain isolation are enforced by the backend and database.  
**Domains:** `school` and `reclass` are separate bounded contexts. This document supersedes any assumption that one tenant-wide credential or sender identity can be reused automatically.

## 1. Non-negotiable invariants

1. A school is a tenant. Every school-owned record is attributable to exactly one `tenant_id`.
2. A user may belong to more than one tenant and may hold different roles in each tenant.
3. Platform authority is separate from tenant membership. A platform administrator does not become a school administrator by virtue of platform access.
4. School and ReClass are separate authorization, payment, messaging, reporting and audit domains.
5. A domain integration is resolved by the tuple `(tenant_id, domain, purpose, environment)`, never by browser route, client-supplied tenant/domain fields, or a global fallback.
6. School and ReClass may use different Daraja consumer keys/secrets, passkeys, shortcode/Paybill/Till, callback configuration, payment accounts and SMS sender IDs.
7. Reuse is permitted only through an explicit persisted sharing assignment. Shared code does not imply shared credentials or accounts.
8. Secret values are write-only from the client perspective. APIs return metadata and test outcomes, never plaintext credentials.
9. A missing or inactive configuration fails closed. No default sender, global Paybill, platform credential or other-domain configuration may be silently substituted.
10. All financial reconciliation and external message delivery are idempotent, audited and safe to retry.

## 2. Identity and workspace contract

### 2.1 Authenticated principal

The server derives the actor from the verified Supabase access token. Client-provided `user_id`, role, tenant ID or platform flag is not authorization evidence.

### 2.2 Platform principal

Platform roles are held in a platform-level authorization record, separate from school memberships. Platform permissions include tenant administration, platform integration administration, platform audit access and explicitly granted support operations.

Platform support access to tenant data must be:
- explicitly initiated for a named tenant and purpose;
- time-limited;
- least-privilege;
- visible in the audit trail;
- revocable independently of platform account access.

### 2.3 Tenant membership

A tenant membership binds `user_id` to `tenant_id`, with status, effective dates and tenant-scoped roles. A user can have multiple memberships. Role selection is only a UI preference; the backend recomputes effective permissions from the authenticated actor, active tenant membership and requested domain.

### 2.4 Domain authorization

The server resolves the active tenant membership and domain permission for each request. ReClass roles do not grant School finance authority; School roles do not grant ReClass finance authority unless an explicit role assignment grants the corresponding permission. Platform roles are not included in tenant-role aggregation.

The current browser role switcher is transitional and must not be treated as a tenant selector. A future tenant switcher must list only server-authorized memberships and must not create authority by writing local storage.

## 3. Domain integration configuration

### 3.1 Canonical configuration key

Every operational integration configuration is scoped by:

```text
tenant_id + domain + provider + purpose + environment
```

Supported domain values:
- `school`
- `reclass`

Supported integration purposes should be explicit (for example `payment_collection`, `sms_notifications`, `email_notifications`). Platform billing is a separate platform-owned purpose and cannot be used as a tenant fallback.

### 3.2 Daraja configuration

School and ReClass each have an independent Daraja configuration. Fields may include:
- encrypted consumer key and consumer secret;
- encrypted passkey;
- shortcode and shortcode type (Paybill, Till or other supported type);
- environment (sandbox or production);
- callback URL and callback-token metadata;
- payment account reference;
- activation and verification state;
- last test timestamp and sanitized test result.

The API client and OAuth implementation may be shared as code. Credential lookup, shortcode, passkey, callback binding and payment-account selection are domain-specific.

### 3.3 SMS configuration

An approved sender profile is separate from provider credentials. A domain sender assignment maps a tenant and domain to one approved sender profile and one eligible provider configuration.

School and ReClass may have different sender IDs. Reuse of one sender profile across both domains requires an explicit assignment for each domain. Sender identity is resolved when the durable notification is claimed for delivery and is recorded on the delivery row.

### 3.4 Explicit sharing

Sharing must be a persisted, auditable assignment with:
- source configuration/profile;
- destination tenant and domain;
- allowed purpose and environment;
- actor and approval;
- start/end dates and revocation status.

Do not implement implicit inheritance or a fallback chain between School, ReClass and Platform configurations.

## 4. API/service contracts

These are logical service contracts. They are not permission to expose secret values through PostgREST or to deploy endpoints before their authorization and persistence layers are implemented.

| Operation | Input | Server-side authority and behavior | Response |
|---|---|---|---|
| List accessible tenants | No tenant ID required | Derive memberships from authenticated actor; platform users use separate platform permission | Tenant IDs, names, membership roles and status |
| Select active tenant | Tenant ID | Verify active membership; store/derive selection server-side or in a signed session context | Authorized tenant context |
| Read domain integration metadata | Domain | Resolve tenant from verified context; require domain integration-view permission | Redacted provider, account label, sender, environment and status |
| Save domain integration | Domain, validated metadata and write-only secrets | Require domain integration-manage permission; encrypt secrets server-side; audit before/after metadata | Redacted configuration metadata |
| Test domain integration | Domain, configuration ID | Require manage permission; test only the selected domain configuration; never return secret material | Sanitized success/failure, timestamp and provider code |
| Activate domain integration | Domain, configuration ID | Require manage permission; require successful test and valid approved sender/account | Activation state |
| Initiate payment | Obligation reference, amount, payer, idempotency key | Derive tenant/domain from persisted obligation; resolve matching active payment account and credentials | Payment intent ID and provider request state |
| Receive provider callback | Provider callback plus per-intent token | Resolve intent from trusted persisted checkout; validate token, amount, payer, shortcode/account and receipt; atomically reconcile | Minimal acknowledgement |
| Enqueue notification | Domain event and recipient reference | Resolve tenant/domain from source record; write durable outbox event in same transaction | Outbox event ID |
| Deliver notification | Claimed outbox item | Worker resolves approved sender/provider by tenant/domain; no fallback; idempotent delivery | Delivery state and provider reference |

### 4.1 Error contract

Use stable machine-readable error codes with safe messages:
- `TENANT_CONTEXT_REQUIRED`
- `TENANT_MEMBERSHIP_REQUIRED`
- `DOMAIN_PERMISSION_DENIED`
- `DOMAIN_CONFIG_NOT_FOUND`
- `DOMAIN_CONFIG_INACTIVE`
- `DOMAIN_CONFIG_TEST_REQUIRED`
- `SENDER_ASSIGNMENT_NOT_FOUND`
- `PAYMENT_ACCOUNT_NOT_FOUND`
- `IDEMPOTENCY_CONFLICT`
- `PROVIDER_REQUEST_OUTCOME_UNKNOWN`

Do not return SQL details, secrets, callback tokens, provider authorization headers or unfiltered provider payloads.

## 5. Payment invariants

1. School fees and ReClass fees have separate obligations, payment intents, transactions, allocations, receipt numbering, ledgers, reconciliation permissions and reports.
2. Every payment intent persists `tenant_id`, `domain`, payment account/configuration reference, obligation reference, amount, currency, payer reference, idempotency key and provider checkout reference.
3. The callback resolves its domain and tenant from the stored payment intent, not request parameters.
4. Reconciliation validates checkout identity, callback token, amount, payer/phone, shortcode/account, provider result and non-empty provider receipt.
5. Provider receipt identity is unique within the appropriate provider/account scope.
6. Reconciliation, allocation, receipt creation, obligation balance update and audit entry occur atomically.
7. Duplicate and concurrent callbacks return the existing terminal result without duplicate ledger entries.
8. An ambiguous STK timeout is not automatically retried as a new payment prompt. The system first resolves the original provider request state.

## 6. Messaging event and delivery contract

Database triggers may create durable domain events/outbox rows in the same transaction as the business change. Triggers must not call HTTP endpoints or perform provider delivery.

Workers:
- claim batches atomically with row locking (for example `FOR UPDATE SKIP LOCKED`);
- use leases and stale-claim recovery;
- enforce idempotency keys and bounded retries/backoff;
- persist sender profile, provider configuration, tenant and domain on each delivery;
- move exhausted events to a dead-letter state;
- never switch sender/provider based on a fallback.

Schedulers remain for genuinely time-based work such as reminders, recurring-session generation, expiry, cleanup and retention. Event-driven delivery should not be polled by a scheduler when an outbox worker/queue can process it.

## 7. Database enforcement

Target schema concepts (final names may differ after migration design):
- `tenants`
- `tenant_memberships`
- `platform_memberships` or equivalent platform-role authority
- `tenant_domain_settings`
- `provider_credentials`
- `payment_accounts`
- `domain_sender_assignments`
- `sender_profiles`
- `payment_intents` and provider-event/reconciliation records
- `domain_events`, `notification_outbox`, `notification_deliveries`

Database requirements:
- tenant ownership columns on every tenant-owned table;
- composite unique keys and foreign keys that include `tenant_id` (and domain where relevant);
- RLS policies based on verified membership and domain permission;
- restricted security-definer functions with fixed search paths and explicit grants;
- no authorization based on user-editable JWT metadata or caller-set GUCs;
- service-role operations use narrowly scoped server-side authorization contracts;
- storage paths and policies are tenant/domain scoped before buckets are enabled.

## 8. Current production compatibility boundary

The audited production project is still effectively single-school: the public schema has no tenant registry or tenant ownership columns. Existing `user_roles`, `school_settings`, `credentials`, `remedial_paybill_settings`, notification workers and payment callbacks are not yet a complete implementation of this contract.

Therefore:
- keep the existing School production configuration intact during the UI phase;
- do not onboard another school;
- do not activate ReClass-specific credential editing against legacy/global credential rows;
- do not write a School sender assignment while the deployed notification worker uses shared sender routing;
- do not deploy a tenant-aware worker until its claim RPC and database schema agree;
- do not run tenant migrations until the full backfill, rollback and two-tenant isolation test plan is ready.


### 8.1 Repository migration history warning

The current migration chain contains `20260911000000_remove_tenancy.sql`, which explicitly drops tenant ownership columns and the `tenants` table, then creates a singleton `school_settings` record. Its companion `20260911000001_functions_no_tenancy.sql` redefines payment and credential routines around global `school_send` credentials. This historical single-school decision conflicts with the approved shared-database target and is superseded by this contract.

Do not edit or replay that migration against production as a shortcut. The forward migration plan must:
- create the tenant and membership foundation first;
- preserve the existing school as the first tenant and retain all existing business IDs;
- backfill ownership using an explicit, reviewed mapping;
- restore tenant/domain-aware credential resolution and payment intents;
- replace global role checks with membership and domain permission checks;
- migrate legacy School settings into the first tenant's School domain;
- keep ReClass configuration separate and unconfigured until explicitly supplied;
- test a clean replay from zero and an upgrade path from the live schema;
- include a rollback/recovery plan and two-tenant RLS tests.

The old migration remains part of historical migration history for clean replay. New forward migrations must restore the approved architecture without silently deleting production data or reusing global credentials.


### 8.2 Verified production identity baseline (read-only, 30 December 2026)

The live project currently exposes one `school_settings` row: `id = 1`, `Malingi High School`, slug `malingi-high`, currency `KES`, academic year `2026`. A read-only count of `user_roles` returned:
- `school_admin`: 3 assignments
- `super_admin`: 2 assignments
- `principal`: 1 assignment
- `bursar`: 1 assignment
- `teacher`: 1 assignment
- `parent`: 1 assignment

A read-only check found 11 non-deleted teacher records, one of which has `remedial_role = 'chairman'`; the other ten have `remedial_role = 'none'`. The active ReClass committee assignment query returned no rows.

This means the existing role records do not yet provide a complete explicit ReClass membership map. Do not automatically convert every School Administrator or Principal into a ReClass administrator. Before enabling the ReClass workspace after migration, map the current ReClass chair from the existing teacher governance record and obtain an explicit approval for any additional ReClass roles. Preserve the existing platform administrator separately from tenant roles.

## 9. Acceptance tests before enabling configuration

- A user with School-only membership cannot read or mutate ReClass finance/integration settings.
- A user with ReClass-only membership cannot read or mutate School finance/integration settings.
- A platform administrator can administer tenant metadata without inheriting tenant finance permissions.
- Two tenants can use different Daraja keys, passkeys, Paybills/Tills and callback settings simultaneously.
- School and ReClass within one tenant can use different Daraja configurations and sender IDs.
- Explicitly shared configurations work only for the destinations recorded in the sharing assignments.
- Missing or inactive configuration fails closed with a stable error.
- Payment callbacks cannot change tenant/domain by altering request fields.
- Duplicate/concurrent callbacks produce one ledger allocation and one receipt.
- Outbox retries do not duplicate external messages.
- Cross-tenant foreign-key references and storage access are rejected by the database.
