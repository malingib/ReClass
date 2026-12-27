-- Per-transaction webhook authentication for ReClass STK callbacks.
ALTER TABLE public.reclass_paybill_transactions
  ADD COLUMN IF NOT EXISTS callback_token_hash text;

COMMENT ON COLUMN public.reclass_paybill_transactions.callback_token_hash IS
  'SHA-256 hash of the random token embedded in the ReClass STK callback URL. Never return the token to the browser.';
