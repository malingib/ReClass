# Tenant foundation implementation contract

Status: design contract only. No schema changes are applied by this document.

## Target boundary

- One shared Supabase project and database.
- `tenants` is the school/customer boundary.
- `tenant_memberships` establishes a user's membership in a tenant.
- `tenant_membership_roles` assigns roles within an explicit domain (`school` or `reclass`).
- `platform_memberships` is independent of tenant membership and holds platform-wide authority.
- A user may have multiple tenant memberships and different roles in each tenant/domain.
- Browser-selected tenant/domain is a requested context only. The backend resolves and verifies membership before any data access.
- No role in one domain implies a role in the other domain.

## Canonical control-plane tables

### tenants
- `id uuid primary key`
- `name text not null`
- `slug text not null unique`
- `status text not null` (proposed: `provisioning`, `active`, `suspended`, `archived`)
- `created_at`, `updated_at`

### tenant_memberships
- `id uuid primary key`
- `tenant_id uuid not null references tenants(id)`
- `user_id uuid not null references auth.users(id)`
- `status text not null` (proposed: `invited`, `active`, `suspended`, `revoked`)
- `created_at`, `updated_at`
- Unique `(tenant_id, user_id)`; index `(user_id, status)`.

### tenant_membership_roles
- `id uuid primary key`
- `tenant_membership_id uuid not null references tenant_memberships(id)`
- `domain text not null check (domain in ('school','reclass'))`
- `role text not null`
- `created_at`
- Unique `(tenant_membership_id, domain, role)`.
- Role values are validated against explicit School and ReClass allow-lists; no implicit role conversion.

### platform_memberships
- `user_id uuid not null references auth.users(id)`
- `role text not null` (initially `platform_admin`, with least-privilege expansion later)
- `status text not null`
- `created_at`, `updated_at`
- Primary/unique key `(user_id, role)`.
- Platform membership never creates school or ReClass membership.

## Domain integration configuration

A tenant/domain integration is a distinct configuration record. School and ReClass are independently configurable even when both use the same provider.

- `tenant_domain_integrations`: tenant_id, domain, provider, purpose, environment, non-secret configuration metadata, referenced credential ID, status, last_tested_at, test_status, created/updated audit fields.
- Unique active configuration policy is enforced for `(tenant_id, domain, provider, purpose, environment)`.
- Daraja purpose is domain-specific. Each domain's consumer key/secret, passkey and other secrets are stored in the existing encrypted credential vault (or a separately reviewed replacement), never in JSON metadata or client-readable tables.
- Shortcode/Paybill/Till and callback configuration are bound to the same tenant/domain integration record.
- The callback resolves the trusted persisted payment intent and its integration record; it never trusts a tenant/domain supplied by the callback body or browser.
- Sharing a credential/account between School and ReClass requires an explicit shared-credential assignment. No fallback from one domain to the other.
- SMS sender identity is separate from provider credentials:
  - `sender_profiles` represents an approved sender identity.
  - `domain_sender_assignments` maps tenant + domain to a sender profile.
  - Reusing a sender profile across domains requires two explicit assignments.
  - No implicit `ESHULE` or other sender fallback when an assignment is missing.

## Existing production conversion

Read-only production baseline observed:
- Existing school: Malingi High School, slug `malingi-high`, currency KES, academic year 2026.
- Existing `school_settings` singleton ID is 1.
- Existing role counts: school_admin 3, super_admin 2, principal 1, bursar 1, teacher 1, parent 1.
- There are 11 non-deleted teacher rows; one has `remedial_role='chairman'`, ten have `remedial_role='none'`.
- No active rows were returned from `reclass_committee_assignments`.
- Current `credentials` inventory contains only two active, untested platform-scoped dummy entries: MobiWave SMS and M-Pesa. They are not usable customer/domain credentials and must not be silently assigned.

Conversion rules:
1. Create exactly one initial tenant for Malingi High School; retain all existing business-row primary keys.
2. Backfill `tenant_id` onto school-owned rows and ReClass-owned rows using that tenant ID.
3. For shared finance tables, preserve the existing `domain` discriminator and add tenant ownership; validate every row's domain before applying domain-specific policies.
4. Move `super_admin` assignments into `platform_memberships`; do not retain them as school roles.
5. Convert existing School roles into School-domain membership roles only after verifying each user ID and preserving account access.
6. Do not automatically create ReClass roles from School roles. The teacher governance marker `remedial_role='chairman'` is evidence to review, not permission to grant a ReClass role. Obtain explicit confirmation for each initial ReClass assignment.
7. Keep ReClass Daraja and SMS sender assignments unconfigured until credentials and sender approvals are explicitly supplied.
8. Preserve existing payment, receipt, reconciliation, payroll, attendance and notification records and relationships.

## Migration order and hard safety gates

1. Create control-plane tables and strict RLS/grants.
2. Seed the first tenant from the singleton school settings row using a stable migration-generated UUID; record the mapping so reruns cannot create another tenant.
3. Backfill memberships and platform memberships without deleting `user_roles` yet.
4. Add nullable tenant ownership columns to every tenant-owned table; backfill and assert zero nulls.
5. Add composite unique keys and tenant-aware foreign keys after validating all existing references.
6. Add domain-aware integration and sender-assignment tables; leave ReClass unconfigured by default.
7. Replace legacy role helpers and tenant GUC trust with database-verified membership checks. Never authorize from user-editable JWT metadata or caller-supplied tenant IDs.
8. Convert RLS table-by-table with separate SELECT/INSERT/UPDATE/DELETE policies and explicit grants. UPDATE policies require both USING and WITH CHECK.
9. Refactor workers, RPCs, triggers and callbacks to derive tenant/domain from trusted rows and transaction context.
10. Add two-tenant positive and negative tests for every exposed table and critical RPC.
11. Only after replay, backfill, restore and isolation tests pass: schedule a reviewed production migration window.

No step in this document authorizes a production schema change, deployment, or role grant.

## Test requirements

- Tenant A cannot read, insert, update, or delete Tenant B records.
- A user who belongs to Tenant A but not Tenant B cannot infer Tenant B through RPCs, views, counts, search, exports, storage paths or notifications.
- A user with School role only cannot use ReClass endpoints; a ReClass role cannot grant School access.
- Platform admins can perform only explicit platform operations and do not gain implicit access to school data.
- Same user may hold separate School and ReClass roles, but each permission is checked against the active tenant and domain.
- Cross-tenant foreign keys and cross-domain finance references are rejected by database constraints.
- School and ReClass Daraja credentials, shortcodes, callbacks, sender IDs, test statuses and activation states remain independent.
- Duplicate and concurrent payment callbacks are idempotent and reconcile against the persisted payment intent.
- Missing sender or payment configuration fails closed with an actionable configuration error.
- Tenant context is transaction-local and cannot leak through pooled connections.

## Known blockers before the first executable migration

- Clean database replay currently fails in historical migration `20260909223224_phase_2e_reclass_rls_hardening_v2.sql`; the role helper terminator is being corrected and replay must be rerun.
- The migration chain contains a later historical tenancy-removal migration; a forward migration must explicitly restore the approved shared-tenant architecture without rewriting production history.
- Supabase CLI is not available in this working session. The executable migration must be generated with `supabase migration new <name>` in the repository environment, then reviewed and replayed. This contract is not a substitute for that migration.


## Credential-vault compatibility findings (production, read-only)

The existing `public.credentials` design must be migrated deliberately; simply adding an integration assignment table is insufficient.

Observed production constraints and functions:
- `credentials.scope` is currently limited to `tenant` or `platform`.
- `credentials.purpose` is currently limited to `school_send` or `platform_billing`.
- Existing uniqueness is global on `(provider, environment, scope)`; both a unique constraint and a duplicate unique index exist.
- Existing `resolve_credential(provider, allow_sandbox)` selects by provider/purpose globally, not by tenant or domain.
- Existing `resolve_reclass_mpesa_credential(allow_sandbox)` selects the first active tenant-scoped M-Pesa credential globally, without tenant or domain.
- Existing `decrypt_reclass_mpesa_credential(id)` validates only scope/provider/purpose/active state; it does not validate tenant/domain ownership.
- Existing `decrypt_credential(id)` likewise checks purpose/active state but has no tenant/domain argument.
- Existing vault encryption uses the `reclass_kek` secret and pgcrypto; preserve the current encrypted payload format until a reviewed rotation/migration plan exists.
- The current inventory has only platform-scoped, untested dummy MobiWave SMS and M-Pesa entries. No usable tenant-specific credentials were observed.

Required forward design:
1. Add explicit `tenant_id` and `domain` ownership to tenant-scoped credentials. Platform credentials remain platform-scoped and cannot satisfy tenant/domain lookups.
2. Replace global tenant credential resolution with a signature requiring `tenant_id`, `domain`, provider, purpose and environment policy. Verify the caller's membership/permission inside the resolver or restrict execution to a trusted server-only path that passes a persisted payment intent ID.
3. Decryption must validate the same ownership tuple before returning secrets. Do not expose raw decrypted values to browser clients.
4. Replace global uniqueness with separate partial unique indexes: one for platform credentials and one for tenant/domain/provider/environment/purpose credentials. Review and remove the duplicate legacy unique index only after confirming the replacement constraint and all dependent code.
5. Expand purpose/provider constraints only as part of the integration model, not by weakening them to arbitrary text.
6. Bind Daraja shortcode/Paybill/Till, callback settings, environment and credential reference together in one tenant+domain integration record. Do not store secrets in the non-secret configuration JSON.
7. Ensure the callback worker resolves credentials from the trusted persisted checkout/payment intent, not from a callback-provided tenant, domain, provider or credential ID.
8. Ensure SMS delivery resolves both the tenant+domain sender assignment and the tenant+domain provider credential. Missing either must fail closed; no global tenant credential or sender fallback.
9. Add tests proving Tenant A School and Tenant A ReClass cannot resolve each other's credentials unless an explicit shared assignment exists; Tenant B cannot resolve either; platform credentials never resolve for tenant traffic.
