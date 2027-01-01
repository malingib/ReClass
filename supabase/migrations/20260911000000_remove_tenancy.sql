-- Compatibility checkpoint: preserve the approved shared-database tenancy model.
--
-- The former version of this migration removed tenant_id from core tables,
-- dropped public.tenants and replaced tenant-aware functions with global
-- single-school implementations. That is incompatible with the approved
-- eShule architecture (shared database, tenant_id ownership and strict RLS).
--
-- Tenant ownership is deliberately retained. This migration is a guarded
-- no-op so historical migration ordering remains stable without destructive
-- schema changes. Do not add tenant-removal statements here.

DO $$
BEGIN
  IF to_regclass('public.tenants') IS NULL THEN
    RAISE EXCEPTION 'tenant foundation missing: public.tenants must exist';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'profiles'
      AND column_name = 'tenant_id'
  ) THEN
    RAISE EXCEPTION 'tenant foundation missing: public.profiles.tenant_id must exist';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_roles'
      AND column_name = 'tenant_id'
  ) THEN
    RAISE EXCEPTION 'tenant foundation missing: public.user_roles.tenant_id must exist';
  END IF;
END
$$;
