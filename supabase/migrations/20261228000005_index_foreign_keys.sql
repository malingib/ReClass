-- Add btree indexes for foreign-key columns that lack a leading covering index.
-- Tables in the current production schema are small; indexes are safe to build in this migration.
DO $$
DECLARE
  fk record;
BEGIN
  FOR fk IN
    SELECT
      n.nspname,
      t.relname,
      c.conname,
      string_agg(format('%I', a.attname), ', ' ORDER BY k.ordinality) AS columns_sql
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY AS k(attnum, ordinality)
    JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = k.attnum
    WHERE c.contype = 'f'
      AND n.nspname = 'public'
    GROUP BY n.nspname, t.relname, c.conname, c.conrelid, c.conkey
    HAVING NOT EXISTS (
      SELECT 1
      FROM pg_index i
      WHERE i.indrelid = c.conrelid
        AND i.indisvalid
        AND i.indnkeyatts >= cardinality(c.conkey)
        AND NOT EXISTS (
          SELECT 1
          FROM generate_subscripts(c.conkey, 1) s
          WHERE i.indkey[s - 1] <> c.conkey[s]
        )
    )
  LOOP
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS %I ON %I.%I (%s)',
      left('idx_fk_' || fk.conname, 63),
      fk.nspname,
      fk.relname,
      fk.columns_sql
    );
  END LOOP;
END;
$$;
