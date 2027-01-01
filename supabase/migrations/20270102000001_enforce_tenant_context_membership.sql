-- Enforce tenant membership before an authenticated caller can change RLS context.
-- user_roles is the current tenant-scoped membership authority; a later
-- tenant_memberships table can replace this lookup without changing callers.

CREATE OR REPLACE FUNCTION public.set_tenant_context(p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF p_tenant_id IS NULL THEN
    RAISE EXCEPTION 'tenant_context_required' USING ERRCODE = '22023';
  END IF;

  -- Trusted service-role workers may set a tenant context for backend work.
  -- Authenticated users must hold an active role assignment in that tenant.
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    IF auth.uid() IS NULL OR NOT EXISTS (
      SELECT 1
      FROM public.user_roles ur
      WHERE ur.user_id = auth.uid()
        AND ur.tenant_id = p_tenant_id
    ) THEN
      RAISE EXCEPTION 'tenant_membership_required' USING ERRCODE = '42501';
    END IF;
  END IF;

  PERFORM set_config('app.tenant_id', p_tenant_id::text, true);
END;
$$;

REVOKE ALL ON FUNCTION public.set_tenant_context(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_tenant_context(uuid) TO authenticated, service_role;
