-- Remove broad authenticated read policies from sensitive operational data.
-- All access is explicitly scoped to the signed-in user, their linked children, or staff permissions.

-- Checkout requests contain phone numbers, payment state and the callback-token hash.
DROP POLICY IF EXISTS checkout_requests_authenticated ON public.checkout_requests;
DROP POLICY IF EXISTS checkout_requests_finance_or_parent_read ON public.checkout_requests;
CREATE POLICY checkout_requests_finance_or_parent_read
  ON public.checkout_requests FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND (
      public.current_user_has_permission('school.finance.view')
      OR public.current_user_can_view_student(student_id)
    )
  );

-- Messages are visible only to their sender and recipient. Inserts go through append_message().
DROP POLICY IF EXISTS messages_authenticated ON public.messages;
DROP POLICY IF EXISTS messages_insert_own ON public.messages;
DROP POLICY IF EXISTS messages_participant_access ON public.messages;
CREATE POLICY messages_participant_access
  ON public.messages FOR SELECT TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND (sender_id = (SELECT auth.uid()) OR recipient_id = (SELECT auth.uid())));

-- Notifications: only the intended user and school-wide in-app broadcasts are readable.
DROP POLICY IF EXISTS notifications_authenticated ON public.notifications;
DROP POLICY IF EXISTS notifications_inapp_self ON public.notifications;
DROP POLICY IF EXISTS notifications_inapp_self_delete ON public.notifications;
CREATE POLICY notifications_inapp_self
  ON public.notifications FOR SELECT TO authenticated
  USING (
    tenant_id = current_setting('app.tenant_id', true)::uuid
    AND channel = 'inapp'
    AND (recipient_user_id IS NULL OR recipient_user_id = (SELECT auth.uid()))
  );
CREATE POLICY notifications_inapp_self_delete
  ON public.notifications FOR DELETE TO authenticated
  USING (tenant_id = current_setting('app.tenant_id', true)::uuid AND channel = 'inapp' AND recipient_user_id = (SELECT auth.uid()));

-- Credentials and platform configuration must use database-backed role checks,
-- never a caller-controlled custom GUC such as app.role.
DROP POLICY IF EXISTS cred_platform ON public.credentials;
DROP POLICY IF EXISTS credentials_super_admin ON public.credentials;
CREATE POLICY credentials_super_admin_read
  ON public.credentials FOR SELECT TO authenticated
  USING ((scope = 'platform' AND public.current_user_has_role('super_admin')) OR (scope = 'tenant' AND tenant_id = current_setting('app.tenant_id', true)::uuid AND public.current_user_has_permission('settings.manage')));
CREATE POLICY credentials_platform_super_admin_manage
  ON public.credentials FOR ALL TO authenticated
  USING (scope = 'platform' AND public.current_user_has_role('super_admin'))
  WITH CHECK (scope = 'platform' AND public.current_user_has_role('super_admin'));

DROP POLICY IF EXISTS platform_config_super_admin ON public.platform_config;
CREATE POLICY platform_config_super_admin
  ON public.platform_config FOR ALL TO authenticated
  USING (public.current_user_has_role('super_admin'))
  WITH CHECK (public.current_user_has_role('super_admin'));

-- Optional SIS, lesson and communications modules are not present in every
-- clean install. Apply their policies only when the corresponding table exists.
DO $$
DECLARE
  tbl text;
BEGIN
  IF to_regclass('public.discipline_cases') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS discipline_authenticated ON public.discipline_cases';
    EXECUTE 'DROP POLICY IF EXISTS discipline_staff_or_guardian_read ON public.discipline_cases';
    EXECUTE 'CREATE POLICY discipline_staff_or_guardian_read ON public.discipline_cases FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_can_view_student(student_id))';
  END IF;

  IF to_regclass('public.sis_admissions') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS sis_admissions_authenticated ON public.sis_admissions';
    EXECUTE 'DROP POLICY IF EXISTS sis_admissions_staff_or_guardian_read ON public.sis_admissions';
    EXECUTE 'CREATE POLICY sis_admissions_staff_or_guardian_read ON public.sis_admissions FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_can_view_student(student_id))';
  END IF;

  IF to_regclass('public.sis_enrollments') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS sis_enrollments_authenticated ON public.sis_enrollments';
    EXECUTE 'DROP POLICY IF EXISTS sis_enrollments_staff_or_guardian_read ON public.sis_enrollments';
    EXECUTE 'CREATE POLICY sis_enrollments_staff_or_guardian_read ON public.sis_enrollments FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_can_view_student(student_id))';
  END IF;

  IF to_regclass('public.student_lifecycle_events') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS student_lifecycle_events_authenticated ON public.student_lifecycle_events';
    EXECUTE 'DROP POLICY IF EXISTS lifecycle_authenticated ON public.student_lifecycle_events';
    EXECUTE 'DROP POLICY IF EXISTS student_lifecycle_events_staff_read ON public.student_lifecycle_events';
    EXECUTE 'CREATE POLICY student_lifecycle_events_staff_read ON public.student_lifecycle_events FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_is_staff())';
  END IF;

  IF to_regclass('public.lessons') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS lessons_authenticated ON public.lessons';
    EXECUTE 'DROP POLICY IF EXISTS lessons_staff_read ON public.lessons';
    EXECUTE 'CREATE POLICY lessons_staff_read ON public.lessons FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_is_staff())';
  END IF;

  IF to_regclass('public.teacher_tasks') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS teacher_tasks_authenticated ON public.teacher_tasks';
    EXECUTE 'DROP POLICY IF EXISTS teacher_tasks_staff_read ON public.teacher_tasks';
    EXECUTE 'CREATE POLICY teacher_tasks_staff_read ON public.teacher_tasks FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_is_staff())';
  END IF;

  IF to_regclass('public.comm_templates') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS comm_templates_authenticated ON public.comm_templates';
    EXECUTE 'DROP POLICY IF EXISTS comm_templates_settings_manage ON public.comm_templates';
    EXECUTE 'CREATE POLICY comm_templates_settings_manage ON public.comm_templates FOR ALL TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_has_permission(''settings.manage'')) WITH CHECK (tenant_id = current_setting(''app.tenant_id'', true)::uuid AND public.current_user_has_permission(''settings.manage''))';
  END IF;

  IF to_regclass('public.comm_announcements') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS comm_announcements_authenticated ON public.comm_announcements';
    EXECUTE 'CREATE POLICY comm_announcements_authenticated ON public.comm_announcements FOR SELECT TO authenticated USING (tenant_id = current_setting(''app.tenant_id'', true)::uuid)';
  END IF;
END
$$;

-- Convert remaining intentionally authenticated read policies away from PUBLIC.
DROP POLICY IF EXISTS fee_types_authenticated ON public.fee_types;
CREATE POLICY fee_types_authenticated ON public.fee_types FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS calendar_authenticated ON public.school_calendar_events;
CREATE POLICY calendar_authenticated ON public.school_calendar_events FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS occurrences_authenticated ON public.session_occurrences;
CREATE POLICY occurrences_authenticated ON public.session_occurrences FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS sessions_authenticated ON public.sessions;
CREATE POLICY sessions_authenticated ON public.sessions FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS sis_classes_authenticated ON public.sis_classes;
CREATE POLICY sis_classes_authenticated ON public.sis_classes FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS subjects_authenticated ON public.subjects;
CREATE POLICY subjects_authenticated ON public.subjects FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS terms_authenticated ON public.terms;
CREATE POLICY terms_authenticated ON public.terms FOR SELECT TO authenticated USING (tenant_id = current_setting('app.tenant_id', true)::uuid);

DROP POLICY IF EXISTS user_roles_self ON public.user_roles;
DROP POLICY IF EXISTS user_roles_self_read ON public.user_roles;
CREATE POLICY user_roles_self_read
  ON public.user_roles FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));
