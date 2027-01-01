-- eShule seed: tenant-aware baseline school and reference data.
WITH tenant AS (
  INSERT INTO public.tenants (name, slug, currency, academic_year, timezone)
  VALUES ('Malingi High School', 'malingi-high', 'KES', '2026', 'Africa/Nairobi')
  ON CONFLICT (slug) DO UPDATE SET name = EXCLUDED.name
  RETURNING id
)
INSERT INTO public.school_settings
  (tenant_id, name, slug, currency, timezone, sms_sender_id, academic_year)
SELECT id, 'Malingi High School', 'malingi-high', 'KES', 'Africa/Nairobi', 'ESHULE', '2026'
FROM tenant
ON CONFLICT (tenant_id) DO NOTHING;

WITH tenant AS (
  SELECT id FROM public.tenants WHERE slug = 'malingi-high'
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
  SELECT id FROM public.tenants WHERE slug = 'malingi-high'
)
INSERT INTO public.fee_types (id, tenant_id, name, amount, due_date, term)
SELECT seed.id, tenant.id, seed.name, seed.amount, seed.due_date::date, seed.term
FROM tenant
CROSS JOIN (VALUES
  ('b0000001-0000-0000-0000-000000000001'::uuid, 'Term 1 Remedial', 5000::numeric, '2026-09-01', 'Term 1'),
  ('b0000001-0000-0000-0000-000000000002'::uuid, 'Exam Prep Bootcamp', 2500::numeric, '2026-11-15', 'Term 1')
) AS seed(id, name, amount, due_date, term)
ON CONFLICT (id) DO NOTHING;
