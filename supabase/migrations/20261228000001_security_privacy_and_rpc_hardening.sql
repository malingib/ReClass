-- eShule security and privacy hardening.
-- Single-school deployment: no tenant_id scoping is introduced.
-- Keep privileged operational queues service-role-only; expose only role-appropriate reads.

-- 1. Narrow student, parent, teacher and profile reads.
CREATE OR REPLACE FUNCTION public.current_user_can_view_student(p_student_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_student_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.students s
    WHERE s.id = p_student_id
      AND s.tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
      AND (
        EXISTS (
          SELECT 1 FROM public.user_roles ur
          WHERE ur.user_id = auth.uid()
            AND ur.tenant_id = s.tenant_id
            AND ur.role IN ('super_admin','school_admin','principal','teacher','bursar','payroll')
        )
        OR EXISTS (
          SELECT 1
          FROM public.guardians_link gl
          JOIN public.parents p ON p.id = gl.parent_id
          WHERE gl.student_id = s.id
            AND gl.tenant_id = s.tenant_id
            AND p.tenant_id = s.tenant_id
            AND p.profile_id = auth.uid()
            AND p.deleted_at IS NULL
        )
      )
  );
$$;
REVOKE ALL ON FUNCTION public.current_user_can_view_student(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_user_can_view_student(uuid) TO authenticated;

DROP POLICY IF EXISTS students_authenticated ON public.students;
DROP POLICY IF EXISTS students_staff_and_guardian_read ON public.students;
CREATE POLICY students_staff_and_guardian_read
  ON public.students FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_can_view_student(id));

DROP POLICY IF EXISTS profiles_authenticated ON public.profiles;
DROP POLICY IF EXISTS profiles_self_or_authorized_directory ON public.profiles;
CREATE POLICY profiles_self_or_authorized_directory
  ON public.profiles FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND (id = auth.uid()
    OR public.current_user_has_any_permission(
      ARRAY['users.manage', 'reclass.committee.manage', 'reclass.committee.view']::text[]
    ))
  );

DROP POLICY IF EXISTS parents_authenticated ON public.parents;
DROP POLICY IF EXISTS parents_staff_or_self_read ON public.parents;
CREATE POLICY parents_staff_or_self_read
  ON public.parents FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND (public.current_user_is_staff() OR profile_id = auth.uid()));

DROP POLICY IF EXISTS guardians_authenticated ON public.guardians_link;
DROP POLICY IF EXISTS guardians_staff_or_self_read ON public.guardians_link;
CREATE POLICY guardians_staff_or_self_read
  ON public.guardians_link FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND (public.current_user_is_staff()
    OR EXISTS (
      SELECT 1 FROM public.parents p
      WHERE p.id = guardians_link.parent_id
        AND p.profile_id = auth.uid()
        AND p.deleted_at IS NULL
    ))
  );

DROP POLICY IF EXISTS teachers_authenticated ON public.teachers;
DROP POLICY IF EXISTS teachers_staff_or_self_read ON public.teachers;
CREATE POLICY teachers_staff_or_self_read
  ON public.teachers FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND (public.current_user_is_staff() OR profile_id = auth.uid()));

-- 2. Financial, payroll and audit data must not be readable by every signed-in user.
DROP POLICY IF EXISTS expenses_authenticated ON public.expenses;
DROP POLICY IF EXISTS expenses_finance_view ON public.expenses;
CREATE POLICY expenses_finance_view
  ON public.expenses FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('school.finance.view'));

DROP POLICY IF EXISTS other_income_authenticated ON public.other_income;
DROP POLICY IF EXISTS other_income_finance_view ON public.other_income;
CREATE POLICY other_income_finance_view
  ON public.other_income FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('school.finance.view'));

DROP POLICY IF EXISTS payroll_runs_authenticated ON public.payroll_runs;
DROP POLICY IF EXISTS payroll_runs_finance_or_self_view ON public.payroll_runs;
CREATE POLICY payroll_runs_finance_or_self_view
  ON public.payroll_runs FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND (public.current_user_has_permission('school.finance.view')
    OR EXISTS (
      SELECT 1 FROM public.teachers t
      WHERE t.id = payroll_runs.teacher_id
        AND t.tenant_id = payroll_runs.tenant_id
        AND t.profile_id = auth.uid()
        AND t.deleted_at IS NULL
    ))
  );

DROP POLICY IF EXISTS audit_log_authenticated ON public.audit_log;
DROP POLICY IF EXISTS audit_log_authorized_read ON public.audit_log;
CREATE POLICY audit_log_authorized_read
  ON public.audit_log FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('audit.view'));

ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS audit_logs_authorized_read ON public.audit_logs;
CREATE POLICY audit_logs_authorized_read
  ON public.audit_logs FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('audit.view'));

-- Invoices are a legacy read-only finance screen; mutations remain unavailable to browser roles.
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.invoices FROM anon;
DROP POLICY IF EXISTS invoices_finance_view ON public.invoices;
CREATE POLICY invoices_finance_view
  ON public.invoices FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('school.finance.view'));

-- 3. Protect internal queues and optional platform metadata tables.
-- Supabase's migration ledger is managed outside the public application schema.
-- Some deployed environments may retain a legacy public._schema_migrations
-- table; guard it dynamically so a clean replay does not require it.
DO $$
BEGIN
  IF to_regclass('public._schema_migrations') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public._schema_migrations ENABLE ROW LEVEL SECURITY';
    REVOKE ALL ON TABLE public._schema_migrations FROM anon, authenticated;
  END IF;

  IF to_regclass('public.domain_events') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public.domain_events ENABLE ROW LEVEL SECURITY';
    REVOKE ALL ON TABLE public.domain_events FROM anon, authenticated;
  END IF;

  IF to_regclass('public.impersonation_tokens') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public.impersonation_tokens ENABLE ROW LEVEL SECURITY';
    REVOKE ALL ON TABLE public.impersonation_tokens FROM anon, authenticated;
  END IF;

  IF to_regclass('public.rate_limits') IS NOT NULL THEN
    EXECUTE 'ALTER TABLE public.rate_limits ENABLE ROW LEVEL SECURITY';
    REVOKE ALL ON TABLE public.rate_limits FROM anon, authenticated;
  END IF;
END
$$;

-- Notification delivery rows are visible only to the recipient or settings administrators.
ALTER TABLE public.notification_deliveries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_deliveries FROM anon;
DROP POLICY IF EXISTS notification_deliveries_recipient_or_admin_read ON public.notification_deliveries;
CREATE POLICY notification_deliveries_recipient_or_admin_read
  ON public.notification_deliveries FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND (recipient_profile_id = auth.uid()
    OR public.current_user_has_permission('settings.manage'))
  );

ALTER TABLE public.notification_templates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_templates FROM anon;
DROP POLICY IF EXISTS notification_templates_settings_read ON public.notification_templates;
CREATE POLICY notification_templates_settings_read
  ON public.notification_templates FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'));
DROP POLICY IF EXISTS notification_templates_settings_manage ON public.notification_templates;
CREATE POLICY notification_templates_settings_manage
  ON public.notification_templates FOR ALL TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'))
  WITH CHECK (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'));

ALTER TABLE public.notification_triggers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_triggers FROM anon;
DROP POLICY IF EXISTS notification_triggers_settings_read ON public.notification_triggers;
CREATE POLICY notification_triggers_settings_read
  ON public.notification_triggers FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'));
DROP POLICY IF EXISTS notification_triggers_settings_manage ON public.notification_triggers;
CREATE POLICY notification_triggers_settings_manage
  ON public.notification_triggers FOR ALL TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'))
  WITH CHECK (tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage'));

-- 4. Harden exposed SECURITY DEFINER RPCs.
CREATE OR REPLACE FUNCTION public.aggregate_payroll_counts(
  p_period_start date,
  p_period_end date
)
RETURNS TABLE(teacher_id uuid, occurrences_count bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.current_user_has_any_permission(
       ARRAY['school.finance.view', 'reclass.payments.view']::text[]
     ) THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  IF p_period_start IS NULL OR p_period_end IS NULL OR p_period_end < p_period_start THEN
    RAISE EXCEPTION 'invalid_period' USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
    SELECT ta.teacher_id, count(*)::bigint
    FROM public.teacher_attendance ta
    JOIN public.session_occurrences so ON ta.occurrence_id = so.id
    WHERE ta.approval_status = 'approved'
      AND ta.deleted_at IS NULL
      AND ta.status IN ('present', 'late')
      AND so.occurs_on >= p_period_start
      AND so.occurs_on <= p_period_end
    GROUP BY ta.teacher_id;
END;
$$;
REVOKE ALL ON FUNCTION public.aggregate_payroll_counts(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.aggregate_payroll_counts(date, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.append_message(
  p_conversation_id uuid,
  p_sender_id uuid,
  p_recipient_id uuid,
  p_body text,
  p_idempotency_key uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_message_id uuid;
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_sender_id THEN
    RAISE EXCEPTION 'message_sender_forbidden' USING ERRCODE = '42501';
  END IF;

  IF p_conversation_id IS NULL OR p_recipient_id IS NULL OR p_idempotency_key IS NULL
     OR length(trim(coalesce(p_body, ''))) = 0 OR length(p_body) > 5000 THEN
    RAISE EXCEPTION 'invalid_message' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = p_sender_id AND deleted_at IS NULL
  ) OR NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = p_recipient_id AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'message_participant_not_found' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = p_sender_id
      AND role IN ('parent', 'teacher', 'school_admin')
  ) THEN
    RAISE EXCEPTION 'message_sender_forbidden' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.messages (
    conversation_id, sender_id, sender_role, recipient_id, body, idempotency_key
  )
  SELECT p_conversation_id, p_sender_id,
         ur.role, p_recipient_id, trim(p_body), p_idempotency_key
    FROM public.user_roles ur
   WHERE ur.user_id = p_sender_id
     AND ur.role IN ('parent', 'teacher', 'school_admin')
   ORDER BY CASE ur.role WHEN 'school_admin' THEN 1 WHEN 'teacher' THEN 2 ELSE 3 END
   LIMIT 1
  ON CONFLICT (idempotency_key) DO NOTHING
  RETURNING id INTO v_message_id;

  IF v_message_id IS NULL THEN
    SELECT id INTO v_message_id
      FROM public.messages
     WHERE idempotency_key = p_idempotency_key;
  END IF;

  RETURN v_message_id;
END;
$$;
REVOKE ALL ON FUNCTION public.append_message(uuid, uuid, uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.append_message(uuid, uuid, uuid, text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_current_term(p_term_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_exists boolean;
BEGIN
  IF auth.uid() IS NULL OR NOT public.current_user_has_permission('settings.manage') THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.terms
    WHERE id = p_term_id AND deleted_at IS NULL
  ) INTO v_exists;

  IF NOT v_exists THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  UPDATE public.terms SET is_current = false WHERE deleted_at IS NULL;
  UPDATE public.terms SET is_current = true WHERE id = p_term_id;

  RETURN jsonb_build_object('status', 'ok', 'term_id', p_term_id);
END;
$$;
REVOKE ALL ON FUNCTION public.set_current_term(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_current_term(uuid) TO authenticated;

-- The notification queue is a worker operation, never a browser RPC.
REVOKE ALL ON FUNCTION public.claim_notifications(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_notifications(integer) TO service_role;

-- Trigger functions are not application RPCs. Their triggers continue to execute.
REVOKE ALL ON FUNCTION public.audit_payment_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_payroll_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_same_tenant_guardian() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_payment_paid() FROM PUBLIC, anon, authenticated;

-- Committee attendance approval already checks the caller's committee right internally.
REVOKE EXECUTE ON FUNCTION public.approve_teacher_attendance(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_teacher_attendance(uuid, text, text) TO authenticated;

-- Waiver RPC is a deprecated invoice-era operation; keep it unavailable to browser callers.
-- grant_waiver was removed by the invoice lifecycle migration; no RPC remains to revoke.

-- 5. Pin search_path on functions flagged by the database linter.
-- Historical deployments differ in which optional RPC overloads exist.
DO $$
DECLARE
  fn text;
  signatures text[] := ARRAY[
    'public.enqueue_payment_reminders()',
    'public.get_dashboard_counts(date,date)',
    'public.get_attendance_overview(date,date)',
    'public.get_admin_dashboard_stats()',
    'public.validate_remedial_paybill_operator(uuid,text,smallint)',
    'public.validate_reclass_committee_role_assignment(uuid,uuid)',
    'public.validate_reclass_paybill_role_operator(uuid,text,smallint)',
    'public.enqueue_session_reminders()',
    'public.notify_unmatched_deposit()',
    'public.notify_attendance_marked()',
    'public.notify_session_allocation()'
  ];
BEGIN
  FOREACH fn IN ARRAY signatures LOOP
    IF to_regprocedure(fn) IS NOT NULL THEN
      EXECUTE format('ALTER FUNCTION %s SET search_path = pg_catalog, public', to_regprocedure(fn));
    END IF;
  END LOOP;
END
$$;

-- 6. Views must run with the querying user's permissions and underlying RLS.
ALTER VIEW public.v_payroll_weekly SET (security_invoker = true);
ALTER VIEW public.sis_stats_view SET (security_invoker = true);
ALTER VIEW public.v_teacher_attendance_daily SET (security_invoker = true);
ALTER VIEW public.v_teacher_payment_breakdown SET (security_invoker = true);
