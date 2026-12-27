-- Per-checkout webhook authentication for Daraja STK callbacks.
-- Safaricom does not provide a configurable x-callback-secret header.
-- Store only a hash; the random bearer token is delivered only in the callback URL.
ALTER TABLE public.checkout_requests
  ADD COLUMN IF NOT EXISTS callback_token_hash text;

COMMENT ON COLUMN public.checkout_requests.callback_token_hash IS
  'SHA-256 hash of the one-time high-entropy token embedded in this STK callback URL. Never return the token to the browser.';
