-- pg_net is non-relocatable on this Supabase installation.
-- Do not DROP/CREATE it merely to silence the advisor: that risks losing queued requests.
-- No eShule application function currently calls pg_net; keep the extension intact.
COMMENT ON EXTENSION pg_net IS
  'Non-relocatable Supabase-managed extension; retained in its installed schema to preserve extension state.';
