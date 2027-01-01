-- eShule seed baseline for the shared multi-tenant database.
-- The historical ReClass migrations may already provision the initial tenant.
-- Resolve it by its stable slug rather than assuming a particular generated ID.

INSERT INTO public.tenants (
  id, name, slug, currency, timezone, sms_sender_id, academic_year
)
VALUES (
  '10000000-0000-4000-8000-000000000001',
  'Malingi High School',
  'malingi-high',
  'KES',
  'Africa/Nairobi',
  'ESHULE',
  '2026'
)
ON CONFLICT DO NOTHING;

WITH tenant AS (
  SELECT id FROM public.tenants WHERE slug = 'malingi-high' AND deleted_at IS NULL
)
INSERT INTO public.subjects (id, tenant_id, name, code)
SELECT seed.id, tenant.id, seed.name, seed.code
FROM tenant
CROSS JOIN (VALUES
  ('a0000001-0000-0000-0000-000000000001'::uuid, 'Mathematics', 'MATH'),
  ('a0000001-0000-0000-0000-000000000002'::uuid, 'English', 'ENG'),
  ('a0000001-0000-0000-0000-000000000003'::uuid, 'Kiswahili', 'KISW'),
  ('a0000001-0000-0000-0000-000000000004'::uuid, 'Sciences', 'SCI')
) AS seed(id, name, code)
ON CONFLICT (id) DO NOTHING;

WITH tenant AS (
  SELECT id FROM public.tenants WHERE slug = 'malingi-high' AND deleted_at IS NULL
)
INSERT INTO public.fee_types (id, tenant_id, name, amount, due_date, term)
SELECT seed.id, tenant.id, seed.name, seed.amount, seed.due_date, seed.term
FROM tenant
CROSS JOIN (VALUES
  ('b0000001-0000-0000-0000-000000000001'::uuid, 'Term 1 Remedial', 5000::numeric, '2026-09-01'::date, 'Term 1'),
  ('b0000001-0000-0000-0000-000000000002'::uuid, 'Exam Prep Bootcamp', 2500::numeric, '2026-11-15'::date, 'Term 1')
) AS seed(id, name, amount, due_date, term)
ON CONFLICT (id) DO NOTHING;
