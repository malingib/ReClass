-- Close remaining RPC authorization gaps and explicitly mark internal-only RLS tables.

-- This helper is used by scheduled/backend workflows, not browser callers.
REVOKE ALL ON FUNCTION public.generate_session_occurrences(uuid, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.generate_session_occurrences(uuid, date) TO service_role;

-- Legacy attendance review RPC previously trusted caller-supplied p_profile_id.
-- Bind that identity to auth.uid() and prevent self-approval.
CREATE OR REPLACE FUNCTION public.review_teacher_attendance(
  p_profile_id uuid,
  p_attendance_id uuid,
  p_decision text,
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_marked_by uuid;
  is_principal boolean;
  is_chairman boolean;
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_profile_id THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  IF p_decision NOT IN ('approved', 'rejected') THEN
    RETURN jsonb_build_object('status', 'invalid_decision');
  END IF;
  IF p_decision = 'rejected' AND nullif(btrim(p_note), '') IS NULL THEN
    RETURN jsonb_build_object('status', 'note_required');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = auth.uid() AND role IN ('principal', 'school_admin')
  ) INTO is_principal;

  SELECT EXISTS (
    SELECT 1 FROM public.teachers
    WHERE profile_id = auth.uid() AND remedial_role = 'chairman' AND deleted_at IS NULL
  ) INTO is_chairman;

  IF NOT (is_principal OR is_chairman) THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT marked_by INTO v_marked_by
  FROM public.teacher_attendance
  WHERE id = p_attendance_id AND approval_status = 'pending' AND deleted_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_pending');
  END IF;
  IF v_marked_by = auth.uid() THEN
    RETURN jsonb_build_object('status', 'self_approval_forbidden');
  END IF;

  UPDATE public.teacher_attendance
  SET approval_status = p_decision,
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      review_note = nullif(btrim(p_note), '')
  WHERE id = p_attendance_id AND approval_status = 'pending' AND deleted_at IS NULL;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_pending');
  END IF;

  RETURN jsonb_build_object('status', p_decision, 'attendance_id', p_attendance_id);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.review_teacher_attendance(uuid, uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_teacher_attendance(uuid, uuid, text, text) TO authenticated;

-- Explicit service-role policies document the intended access for internal tables.
DROP POLICY IF EXISTS schema_migrations_service_role_only ON public._schema_migrations;
CREATE POLICY schema_migrations_service_role_only ON public._schema_migrations
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS domain_events_service_role_only ON public.domain_events;
CREATE POLICY domain_events_service_role_only ON public.domain_events
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS impersonation_tokens_service_role_only ON public.impersonation_tokens;
CREATE POLICY impersonation_tokens_service_role_only ON public.impersonation_tokens
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS rate_limits_service_role_only ON public.rate_limits;
CREATE POLICY rate_limits_service_role_only ON public.rate_limits
  FOR ALL TO service_role USING (true) WITH CHECK (true);
