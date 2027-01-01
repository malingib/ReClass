-- Cross-tenant RLS isolation checks against the clean local Supabase database.
-- A single DO statement is used because supabase db query executes one prepared
-- statement per invocation. All fixtures and role changes are rolled back.

DO $$
DECLARE
  v_tenant_a uuid;
  v_tenant_b uuid := '20000000-0000-4000-8000-000000000002';
  v_count integer;
  v_other integer;
BEGIN
  SELECT id INTO v_tenant_a
  FROM public.tenants
  WHERE slug = 'malingi-high' AND deleted_at IS NULL
  LIMIT 1;

  IF v_tenant_a IS NULL THEN
    RAISE EXCEPTION 'CI tenant A fixture missing';
  END IF;

  INSERT INTO public.tenants (id, name, slug, currency, timezone)
  VALUES (v_tenant_b, 'CI Tenant B', '__ci_tenant_b__', 'KES', 'Africa/Nairobi')
  ON CONFLICT DO NOTHING;

  INSERT INTO public.subjects (id, tenant_id, name, code)
  VALUES
    ('90000000-0000-4000-8000-000000000001', v_tenant_a, 'CI Tenant A Subject', 'CI-A'),
    ('90000000-0000-4000-8000-000000000002', v_tenant_b, 'CI Tenant B Subject', 'CI-B')
  ON CONFLICT (id) DO NOTHING;

  PERFORM set_config('app.tenant_id', v_tenant_a::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  SELECT count(*) INTO v_count
  FROM public.subjects
  WHERE id = '90000000-0000-4000-8000-000000000001';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'tenant A cannot read its own subject; expected 1, got %', v_count;
  END IF;

  SELECT count(*) INTO v_other
  FROM public.subjects
  WHERE id = '90000000-0000-4000-8000-000000000002';
  IF v_other <> 0 THEN
    RAISE EXCEPTION 'CROSS-TENANT READ LEAK: tenant A can read tenant B subject';
  END IF;

  PERFORM set_config('app.tenant_id', v_tenant_b::text, true);

  SELECT count(*) INTO v_count
  FROM public.subjects
  WHERE id = '90000000-0000-4000-8000-000000000002';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'tenant B cannot read its own subject; expected 1, got %', v_count;
  END IF;

  SELECT count(*) INTO v_other
  FROM public.subjects
  WHERE id = '90000000-0000-4000-8000-000000000001';
  IF v_other <> 0 THEN
    RAISE EXCEPTION 'CROSS-TENANT READ LEAK: tenant B can read tenant A subject';
  END IF;

  EXECUTE 'RESET ROLE';
END
$$;
