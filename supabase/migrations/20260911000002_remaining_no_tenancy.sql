-- Compatibility checkpoint: retain tenant ownership on remaining domain data.
--
-- The former migration removed tenant_id from messages and other operational
-- tables and replaced tenant-aware RPC/view definitions. The approved design
-- requires tenant ownership across SIS, ReClass, finance, messaging and audit.
--
-- Earlier tenant-aware definitions remain authoritative. This guarded no-op
-- keeps the historical version in sequence while preventing silent tenancy
-- removal during a clean replay.

DO $$
DECLARE
  required_table text;
BEGIN
  IF to_regclass('public.tenants') IS NULL THEN
    RAISE EXCEPTION 'tenant foundation missing before remaining tenancy checkpoint';
  END IF;

  FOREACH required_table IN ARRAY ARRAY[
    'students', 'parents', 'teachers', 'sessions', 'session_occurrences',
    'teacher_attendance', 'invoices', 'payments', 'checkout_requests',
    'messages', 'audit_log'
  ] LOOP
    IF to_regclass(format('public.%I', required_table)) IS NOT NULL
       AND NOT EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public'
           AND table_name = required_table
           AND column_name = 'tenant_id'
       ) THEN
      RAISE EXCEPTION 'tenant ownership missing: public.%.tenant_id', required_table;
    END IF;
  END LOOP;
END
$$;
