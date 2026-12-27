-- Evaluate auth.uid() once per statement rather than once per row in RLS policies.
DROP POLICY IF EXISTS teacher_attendance_authorized_view ON public.teacher_attendance;
CREATE POLICY teacher_attendance_authorized_view ON public.teacher_attendance FOR SELECT TO authenticated
USING (
  public.current_user_has_reclass_permission('reclass.attendance.view')
  OR EXISTS (
    SELECT 1 FROM public.teachers t
    WHERE t.id = teacher_attendance.teacher_id
      AND t.profile_id = (SELECT auth.uid())
      AND t.deleted_at IS NULL
  )
);

DROP POLICY IF EXISTS role_permissions_authenticated_read ON public.role_permissions;
CREATE POLICY role_permissions_authenticated_read ON public.role_permissions FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS profiles_self_or_authorized_directory ON public.profiles;
CREATE POLICY profiles_self_or_authorized_directory ON public.profiles FOR SELECT TO authenticated
USING (
  id = (SELECT auth.uid())
  OR public.current_user_has_any_permission(ARRAY['users.manage','reclass.committee.manage','reclass.committee.view']::text[])
);

DROP POLICY IF EXISTS parents_staff_or_self_read ON public.parents;
CREATE POLICY parents_staff_or_self_read ON public.parents FOR SELECT TO authenticated
USING (public.current_user_is_staff() OR profile_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS guardians_staff_or_self_read ON public.guardians_link;
CREATE POLICY guardians_staff_or_self_read ON public.guardians_link FOR SELECT TO authenticated
USING (
  public.current_user_is_staff()
  OR EXISTS (
    SELECT 1 FROM public.parents p
    WHERE p.id = guardians_link.parent_id
      AND p.profile_id = (SELECT auth.uid())
      AND p.deleted_at IS NULL
  )
);

DROP POLICY IF EXISTS teachers_staff_or_self_read ON public.teachers;
CREATE POLICY teachers_staff_or_self_read ON public.teachers FOR SELECT TO authenticated
USING (public.current_user_is_staff() OR profile_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS teacher_payment_receipts_teacher_view ON public.teacher_payment_receipts;
CREATE POLICY teacher_payment_receipts_teacher_view ON public.teacher_payment_receipts FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.teachers t
    WHERE t.id = teacher_payment_receipts.teacher_id
      AND t.profile_id = (SELECT auth.uid())
      AND t.deleted_at IS NULL
  )
);

DROP POLICY IF EXISTS payment_receipts_self_view ON public.payment_receipts;
CREATE POLICY payment_receipts_self_view ON public.payment_receipts FOR SELECT TO authenticated
USING (payer_profile_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS notification_event_catalog_authenticated_view ON public.notification_event_catalog;
CREATE POLICY notification_event_catalog_authenticated_view ON public.notification_event_catalog FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS payroll_runs_finance_or_self_view ON public.payroll_runs;
CREATE POLICY payroll_runs_finance_or_self_view ON public.payroll_runs FOR SELECT TO authenticated
USING (
  public.current_user_has_permission('school.finance.view')
  OR EXISTS (
    SELECT 1 FROM public.teachers t
    WHERE t.id = payroll_runs.teacher_id
      AND t.profile_id = (SELECT auth.uid())
      AND t.deleted_at IS NULL
  )
);

DROP POLICY IF EXISTS notification_deliveries_recipient_or_admin_read ON public.notification_deliveries;
CREATE POLICY notification_deliveries_recipient_or_admin_read ON public.notification_deliveries FOR SELECT TO authenticated
USING (
  recipient_profile_id = (SELECT auth.uid())
  OR public.current_user_has_permission('settings.manage')
);

DROP POLICY IF EXISTS reclass_obligations_parent_view ON public.reclass_obligations;
CREATE POLICY reclass_obligations_parent_view ON public.reclass_obligations FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.guardians_link gl
    JOIN public.parents p ON p.id = gl.parent_id
    WHERE gl.student_id = reclass_obligations.student_id
      AND p.profile_id = (SELECT auth.uid())
      AND p.deleted_at IS NULL
  )
);

DROP POLICY IF EXISTS payments_parent_view ON public.payments;
CREATE POLICY payments_parent_view ON public.payments FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.guardians_link gl
    JOIN public.parents p ON p.id = gl.parent_id
    WHERE gl.student_id = payments.student_id
      AND p.profile_id = (SELECT auth.uid())
      AND p.deleted_at IS NULL
  )
);
