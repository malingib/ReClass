import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const allowedOrigins = [Deno.env.get('PUBLIC_URL') ?? '', 'http://localhost:5173', 'http://127.0.0.1:5173', 'https://app.reclass.co.ke', 'https://staging.reclass.co.ke'].filter(Boolean);
function corsHeaders(req?: Request): Record<string, string> {
  const origin = req?.headers.get('origin') ?? '';
  return { 'Access-Control-Allow-Origin': allowedOrigins.includes(origin) ? origin : (allowedOrigins[0] || '*'), 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Access-Control-Allow-Headers': 'Content-Type, Authorization, apikey, X-Client-Info' };
}
function json(body: Record<string, unknown>, status = 200, req?: Request): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders(req), 'Content-Type': 'application/json' } });
}
function badRequest(code: string, req?: Request): Response { return json({ error: code }, 400, req); }
function unauthorized(req?: Request): Response { return json({ error: 'UNAUTHORIZED' }, 401, req); }
function internalError(req?: Request): Response { return json({ error: 'INTERNAL_ERROR' }, 500, req); }
function handleOptions(req: Request): Response { return new Response('ok', { headers: corsHeaders(req) }); }

const supabaseUrl = Deno.env.get('SUPABASE_URL');
const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
if (!supabaseUrl || !serviceRoleKey || !anonKey) throw new Error('Supabase service configuration is missing');
const supabase = createClient(supabaseUrl, serviceRoleKey);

async function verifyAuth(authorization: string | null): Promise<{ id: string } | null> {
  if (!authorization) return null;
  const token = authorization.replace(/^Bearer\\s+/i, '');
  if (!token) return null;
  const userClient = createClient(supabaseUrl!, anonKey!, { global: { headers: { Authorization: `Bearer ${token}` } } });
  const { data, error } = await userClient.auth.getUser();
  return error || !data.user ? null : { id: data.user.id };
}

async function getPlatformConfig(keys: string[]): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  for (const key of keys) {
    const value = Deno.env.get(key.toUpperCase());
    if (value) out[key] = value;
  }
  const missing = keys.filter((key) => !(key in out));
  if (missing.length) {
    const { data, error } = await supabase.rpc('get_platform_config');
    if (!error && data && typeof data === 'object') {
      for (const key of missing) {
        const value = (data as Record<string, unknown>)[key];
        if (typeof value === 'string' && value) out[key] = value;
      }
    }
  }
  return out;
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

const MAX_RETRIES = 2;

async function fetchWithRetry(url: string, options: RequestInit, attempt = 0): Promise<Response> {
  try {
    return await fetch(url, options);
  } catch (error) {
    if (attempt >= MAX_RETRIES) throw error;
    await new Promise((resolve) => setTimeout(resolve, 400 * 2 ** attempt));
    return fetchWithRetry(url, options, attempt + 1);
  }
}

function normalizePhone(value: string): string | null {
  const digits = value.replace(/[\s\-().+]/g, '');
  const normalized = digits.startsWith('0') ? `254${digits.slice(1)}` : digits.startsWith('7') ? `254${digits}` : digits;
  return /^254[17]\d{8}$/.test(normalized) ? normalized : null;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return handleOptions(req);
  if (req.method !== 'POST') return json({ error: 'METHOD_NOT_ALLOWED' }, 405, req);

  try {
    const user = await verifyAuth(req.headers.get('Authorization'));
    if (!user) return unauthorized(req);

    const body = await req.json();
    const obligationId = typeof body?.obligation_id === 'string' ? body.obligation_id : '';
    const amount = Number(body?.amount);
    const phone = typeof body?.phone === 'string' ? normalizePhone(body.phone) : null;
    if (!obligationId || !Number.isFinite(amount) || amount <= 0 || !phone) {
      return badRequest('INVALID_REQUEST', req);
    }

    const supabase = getServiceClient();
    const { data: initiated, error: initiateError } = await supabase.rpc('initiate_parent_reclass_payment', {
      p_obligation_id: obligationId,
      p_amount: amount,
      p_phone: phone,
    });
    if (initiateError) {
      console.error('[reclass-stk] parent payment initiation failed:', initiateError.message);
      return json({ error: 'PAYMENT_NOT_ALLOWED', message: initiateError.message }, 400, req);
    }

    const transactionId = initiated?.transaction_id;
    const accountReference = initiated?.account_reference;
    if (!transactionId || !accountReference) return internalError(req);

    // Credential resolution/decryption is restricted to the service role. No
    // credential material is returned to the browser or to authenticated RPCs.
    const { data: credentialId, error: credentialError } = await supabase.rpc('resolve_reclass_mpesa_credential', {
      p_allow_sandbox: false,
    });
    if (credentialError || !credentialId) {
      console.error('[reclass-stk] M-Pesa credential resolution failed:', credentialError?.message);
      return internalError(req);
    }

    const { data: credential, error: decryptError } = await supabase.rpc('decrypt_reclass_mpesa_credential', {
      p_id: credentialId,
    });
    if (decryptError || !credential) {
      console.error('[reclass-stk] M-Pesa credential decryption failed:', decryptError?.message);
      return internalError(req);
    }

    const environment = credential.environment === 'sandbox' ? 'sandbox' : 'production';
    const base = environment === 'sandbox' ? 'https://sandbox.safaricom.co.ke' : 'https://api.safaricom.co.ke';
    const auth = btoa(`${credential.consumer_key}:${credential.consumer_secret}`);
    const oauthResponse = await fetchWithRetry(`${base}/oauth/v1/generate?grant_type=client_credentials`, {
      headers: { Authorization: `Basic ${auth}` },
    });
    if (!oauthResponse.ok) {
      console.error('[reclass-stk] Daraja OAuth failed:', oauthResponse.status);
      return internalError(req);
    }
    const oauth = await oauthResponse.json();
    if (!oauth.access_token) return internalError(req);

    const timestamp = new Date().toISOString().replace(/[-:.TZ]/g, '').slice(0, 14);
    const password = btoa(`${credential.passkey}${credential.shortcode}${timestamp}`);
    const { public_url } = await getPlatformConfig(supabase, ['public_url']);
    if (!public_url) return internalError(req);

    const callbackToken = `${crypto.randomUUID()}.${crypto.randomUUID()}`;
    const callbackTokenHash = await sha256Hex(callbackToken);
    const { error: tokenError } = await supabase.from('reclass_paybill_transactions')
      .update({ callback_token_hash: callbackTokenHash })
      .eq('id', transactionId);
    if (tokenError) {
      console.error('[reclass-stk] callback token persistence failed:', tokenError.message);
      await supabase.rpc('fail_reclass_paybill_transaction', { p_transaction_id: transactionId, p_reason: 'callback_token_persistence_failed' });
      return internalError(req);
    }
    const callbackUrl = `${public_url.replace(/\\/+$/, '')}/functions/v1/reclass-mpesa-callback?token=${encodeURIComponent(callbackToken)}`;
    const stkResponse = await fetchWithRetry(`${base}/mpesa/stkpush/v1/processrequest`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${oauth.access_token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        BusinessShortCode: credential.shortcode,
        Password: password,
        Timestamp: timestamp,
        TransactionType: 'CustomerPayBillOnline',
        Amount: amount,
        PartyA: phone,
        PartyB: credential.shortcode,
        PhoneNumber: phone,
        CallBackURL: callbackUrl,
        AccountReference: String(accountReference).slice(0, 12),
        TransactionDesc: 'eShule ReClass payment',
      }),
    });

    const stk = await stkResponse.json().catch(() => ({}));
    const checkoutId = stk?.CheckoutRequestID;
    if (stk?.ResponseCode !== '0' || typeof checkoutId !== 'string' || !checkoutId) {
      await supabase.rpc('fail_reclass_paybill_transaction', {
        p_transaction_id: transactionId,
        p_reason: typeof stk?.ResponseDescription === 'string' ? stk.ResponseDescription : 'M-Pesa STK rejected',
      });
      return json({ error: 'STK_REJECTED', message: stk?.ResponseDescription ?? 'M-Pesa rejected the request' }, 400, req);
    }

    const { data: submitted, error: submitError } = await supabase.rpc('submit_parent_reclass_stk', {
      p_transaction_id: transactionId,
      p_checkout_id: checkoutId,
    });
    if (submitError) {
      console.error('[reclass-stk] transaction submit failed:', submitError.message);
      return internalError(req);
    }

    return json({
      ok: true,
      transaction_id: transactionId,
      checkout_request_id: checkoutId,
      status: submitted?.status ?? 'submitted',
      customer_message: stk?.CustomerMessage ?? 'Please complete the M-Pesa prompt on your phone.',
    }, 200, req);
  } catch (error) {
    console.error('[reclass-stk] unexpected error:', error instanceof Error ? error.message : String(error));
    return internalError(req);
  }
});
