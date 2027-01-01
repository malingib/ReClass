-- Compatibility checkpoint: retain tenant-aware RPCs and trigger functions.
--
-- The former migration replaced tenant-scoped credential resolution,
-- notification claiming and payment reconciliation with global implementations.
-- Those replacements are not valid for a multi-school shared database.
--
-- Keep the tenant-aware definitions created by earlier migrations. This
-- guarded no-op preserves migration history without weakening isolation.

DO $$
BEGIN
  IF to_regclass('public.tenants') IS NULL THEN
    RAISE EXCEPTION 'tenant foundation missing before tenant-aware RPC checkpoint';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'credentials'
      AND column_name = 'tenant_id'
  ) THEN
    RAISE EXCEPTION 'tenant-scoped credentials are required';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'notifications'
      AND column_name = 'tenant_id'
  ) THEN
    RAISE EXCEPTION 'tenant-scoped notifications are required';
  END IF;
END
$$;
