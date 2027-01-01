-- Cross-tenant RLS isolation checks against the clean local Supabase database.
-- A single DO statement is used because supabase db query executes one prepared
-- statement per invocation. All fixtures and role changes are rolled back.

DO $$
DECLARE
  v_tenant_a uuid;
  v_tenant_b uuid := '20000000-0000-4000-8000-000000000002';
  v_count integer;
  v_other integer;
  v_affected integer;
  v_policy record;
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

  INSERT INTO public.fee_types (id, tenant_id, name, amount)
  VALUES
    ('90000000-0000-4000-8000-000000000011', v_tenant_a, 'CI Tenant A Fee', 10),
    ('90000000-0000-4000-8000-000000000012', v_tenant_b, 'CI Tenant B Fee', 20)
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.comm_announcements (id, tenant_id, title, body)
  VALUES
    ('90000000-0000-4000-8000-000000000021', v_tenant_a, 'CI Tenant A Notice', 'Tenant A only'),
    ('90000000-0000-4000-8000-000000000022', v_tenant_b, 'CI Tenant B Notice', 'Tenant B only')
  ON CONFLICT (id) DO NOTHING;

  -- Every permissive policy on tenant-owned tables must itself carry a
  -- tenant predicate. PostgreSQL ORs permissive policies, so one broad policy
  -- can defeat an otherwise correct tenant_isolation policy.
  FOR v_policy IN
    SELECT p.tablename, p.policyname, p.cmd, p.qual, p.with_check
    FROM pg_policies p
    JOIN information_schema.columns c
      ON c.table_schema = p.schemaname
     AND c.table_name = p.tablename
     AND c.column_name = 'tenant_id'
    WHERE p.schemaname = 'public'
      AND p.roles && ARRAY['authenticated','anon','public']::name[]
      AND p.tablename NOT IN ('user_roles', 'credentials')
  LOOP
    IF v_policy.cmd IN ('r','w','d','*')
       AND coalesce(v_policy.qual, '') !~* 'tenant_id' THEN
      RAISE EXCEPTION 'UNSCOPED RLS POLICY: %.% lacks tenant predicate in USING',
        v_policy.tablename, v_policy.policyname;
    END IF;
    IF v_policy.cmd IN ('a','w','*')
       AND coalesce(v_policy.with_check, v_policy.qual, '') !~* 'tenant_id' THEN
      RAISE EXCEPTION 'UNSCOPED RLS POLICY: %.% lacks tenant predicate in WITH CHECK',
        v_policy.tablename, v_policy.policyname;
    END IF;
  END LOOP;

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

  SELECT count(*) INTO v_count FROM public.fee_types
  WHERE id = '90000000-0000-4000-8000-000000000011';
  IF v_count <> 1 THEN RAISE EXCEPTION 'tenant A cannot read its own fee type'; END IF;
  SELECT count(*) INTO v_other FROM public.fee_types
  WHERE id = '90000000-0000-4000-8000-000000000012';
  IF v_other <> 0 THEN RAISE EXCEPTION 'CROSS-TENANT READ LEAK: fee_types'; END IF;

  SELECT count(*) INTO v_count FROM public.comm_announcements
  WHERE id = '90000000-0000-4000-8000-000000000021';
  IF v_count <> 1 THEN RAISE EXCEPTION 'tenant A cannot read its own announcement'; END IF;
  SELECT count(*) INTO v_other FROM public.comm_announcements
  WHERE id = '90000000-0000-4000-8000-000000000022';
  IF v_other <> 0 THEN RAISE EXCEPTION 'CROSS-TENANT READ LEAK: comm_announcements'; END IF;

  -- If browser writes are granted, verify RLS still rejects another tenant's row.
  IF has_table_privilege('authenticated', 'public.subjects', 'UPDATE') THEN
    UPDATE public.subjects SET name = 'ILLEGAL CROSS TENANT UPDATE'
    WHERE id = '90000000-0000-4000-8000-000000000002';
    GET DIAGNOSTICS v_affected = ROW_COUNT;
    IF v_affected <> 0 THEN
      RAISE EXCEPTION 'CROSS-TENANT WRITE LEAK: tenant A updated tenant B subject';
    END IF;
  END IF;

  IF has_table_privilege('authenticated', 'public.subjects', 'INSERT') THEN
    BEGIN
      INSERT INTO public.subjects (tenant_id, name, code)
      VALUES (v_tenant_b, 'ILLEGAL CROSS TENANT INSERT', 'CI-ILLEGAL');
      RAISE EXCEPTION 'CROSS-TENANT INSERT LEAK: tenant A inserted into tenant B';
    EXCEPTION
      WHEN insufficient_privilege THEN NULL;
    END;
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

  SELECT count(*) INTO v_count FROM public.fee_types
  WHERE id = '90000000-0000-4000-8000-000000000012';
  IF v_count <> 1 THEN RAISE EXCEPTION 'tenant B cannot read its own fee type'; END IF;
  SELECT count(*) INTO v_other FROM public.fee_types
  WHERE id = '90000000-0000-4000-8000-000000000011';
  IF v_other <> 0 THEN RAISE EXCEPTION 'CROSS-TENANT READ LEAK: fee_types inverse'; END IF;

  SELECT count(*) INTO v_count FROM public.comm_announcements
  WHERE id = '90000000-0000-4000-8000-000000000022';
  IF v_count <> 1 THEN RAISE EXCEPTION 'tenant B cannot read its own announcement'; END IF;
  SELECT count(*) INTO v_other FROM public.comm_announcements
  WHERE id = '90000000-0000-4000-8000-000000000021';
  IF v_other <> 0 THEN RAISE EXCEPTION 'CROSS-TENANT READ LEAK: comm_announcements inverse'; END IF;

  -- A caller without a user_roles assignment must not be able to choose
  -- an arbitrary tenant by invoking the public context RPC.
  PERFORM set_config('request.jwt.claim.sub', '30000000-0000-4000-8000-000000000003', true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM set_config('app.tenant_id', '', true);

  BEGIN
    PERFORM public.set_tenant_context(v_tenant_b);
    RAISE EXCEPTION 'UNAUTHORIZED TENANT CONTEXT CHANGE WAS ACCEPTED';
  EXCEPTION
    WHEN insufficient_privilege THEN
      NULL;
  END;

  IF nullif(current_setting('app.tenant_id', true), '') IS NOT NULL THEN
    RAISE EXCEPTION 'unauthorized tenant context changed app.tenant_id';
  END IF;

  EXECUTE 'RESET ROLE';
END
$$;
