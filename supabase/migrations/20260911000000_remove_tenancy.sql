-- Compatibility checkpoint: preserve the approved shared-database tenancy model.
--
-- The former version of this migration removed tenant_id from core tables,
-- dropped public.tenants and replaced tenant-aware functions with global
-- single-school implementations. That is incompatible with the approved
-- eShule architecture (shared database, tenant_id ownership and strict RLS).
--
-- Tenant ownership is deliberately retained. The legacy invoices screen was
-- historically dropped while its read-only reporting view and later security
-- policy still depend on it, so restore it here with tenant ownership.

CREATE TABLE IF NOT EXISTS public.invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE RESTRICT,
  student_id uuid NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
  fee_type_id uuid REFERENCES public.fee_types(id) ON DELETE SET NULL,
  amount_due numeric(10,2) NOT NULL CHECK (amount_due >= 0),
  amount_paid numeric(10,2) NOT NULL DEFAULT 0 CHECK (amount_paid >= 0),
  status text NOT NULL DEFAULT 'unpaid'
    CHECK (status IN ('unpaid','partial','paid','waived','overpaid')),
  due_date date,
  created_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz,
  CONSTRAINT invoices_tenant_id_id_key UNIQUE (tenant_id, id)
);

-- If an older environment already has the legacy table, add tenant ownership
-- and backfill it only from the authoritative student relationship.
ALTER TABLE public.invoices
  ADD COLUMN IF NOT EXISTS tenant_id uuid REFERENCES public.tenants(id) ON DELETE RESTRICT;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.invoices i
    LEFT JOIN public.students s ON s.id = i.student_id
    WHERE i.tenant_id IS NULL AND s.tenant_id IS NULL
  ) THEN
    RAISE EXCEPTION 'cannot infer tenant for legacy invoice rows';
  END IF;

  UPDATE public.invoices i
     SET tenant_id = s.tenant_id
    FROM public.students s
   WHERE i.student_id = s.id
     AND i.tenant_id IS NULL;

  IF EXISTS (SELECT 1 FROM public.invoices WHERE tenant_id IS NULL) THEN
    RAISE EXCEPTION 'invoice tenant backfill incomplete';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.invoices'::regclass
      AND conname = 'invoices_tenant_id_id_key'
  ) THEN
    ALTER TABLE public.invoices
      ADD CONSTRAINT invoices_tenant_id_id_key UNIQUE (tenant_id, id);
  END IF;
END
$$;

ALTER TABLE public.invoices ALTER COLUMN tenant_id SET NOT NULL;
CREATE INDEX IF NOT EXISTS invoices_tenant_student_idx
  ON public.invoices (tenant_id, student_id)
  WHERE deleted_at IS NULL;

-- Tenant-owned school settings. This replaces the former global singleton.
CREATE TABLE IF NOT EXISTS public.school_settings (
  tenant_id uuid PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
  name text NOT NULL,
  slug text NOT NULL,
  logo_url text,
  currency text NOT NULL DEFAULT 'KES',
  academic_year text DEFAULT '2026',
  timezone text NOT NULL DEFAULT 'Africa/Nairobi',
  sms_sender_id text,
  mpesa_shortcode text,
  mpesa_paybill text,
  kcb_account_no text,
  school_payment_channel text DEFAULT 'bank',
  remedial_payment_channel text DEFAULT 'mpesa',
  payroll_rate_per_session numeric(10,2),
  settings jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid
);

CREATE UNIQUE INDEX IF NOT EXISTS school_settings_tenant_slug_uidx
  ON public.school_settings (tenant_id, slug);

ALTER TABLE public.school_settings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS school_settings_tenant_access ON public.school_settings;
CREATE POLICY school_settings_tenant_access
  ON public.school_settings FOR ALL TO authenticated
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

-- Guard the tenancy foundation; never silently convert this database to
-- single-school mode.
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
