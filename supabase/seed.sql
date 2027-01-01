-- eShule seed baseline for the shared multi-tenant database.
-- This creates one initial tenant only; additional schools are provisioned
-- independently and never share tenant-owned records by default.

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
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.subjects (id, tenant_id, name, code)
VALUES
  ('a0000001-0000-0000-0000-000000000001', '10000000-0000-4000-8000-000000000001', 'Mathematics', 'MATH'),
  ('a0000001-0000-0000-0000-000000000002', '10000000-0000-4000-8000-000000000001', 'English', 'ENG'),
  ('a0000001-0000-0000-0000-000000000003', '10000000-0000-4000-8000-000000000001', 'Kiswahili', 'KISW'),
  ('a0000001-0000-0000-0000-000000000004', '10000000-0000-4000-8000-000000000001', 'Sciences', 'SCI')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.fee_types (id, tenant_id, name, amount, due_date, term)
VALUES
  ('b0000001-0000-0000-0000-000000000001', '10000000-0000-4000-8000-000000000001', 'Term 1 Remedial', 5000, '2026-09-01', 'Term 1'),
  ('b0000001-0000-0000-0000-000000000002', '10000000-0000-4000-8000-000000000001', 'Exam Prep Bootcamp', 2500, '2026-11-15', 'Term 1')
ON CONFLICT (id) DO NOTHING;
