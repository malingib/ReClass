-- pg_net is not used by application functions; keep extensions out of public.
ALTER EXTENSION pg_net SET SCHEMA extensions;
