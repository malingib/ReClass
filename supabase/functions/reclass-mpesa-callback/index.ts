import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const supabaseUrl = Deno.env.get('SUPABASE_URL');
const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if (!supabaseUrl || !serviceRoleKey) throw new Error('Supabase service configuration is missing');
const supabase = createClient(supabaseUrl, serviceRoleKey);
const MAX_BODY_BYTES = 10_240;

type CallbackItem = { Name?: string; Value?: string | number };
type StkCallback = {
  ResultCode?: number;
  ResultDesc?: string;
  CheckoutRequestID?: string;
  CallbackMetadata?: { Item?: CallbackItem[] };
};

function json(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}
async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}
function constantTimeEqual(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return diff === 0;
}
function metadataValue(stk: StkCallback, name: string): string | number | null {
  return stk.CallbackMetadata?.Item?.find((entry) => entry?.Name === name)?.Value ?? null;
}
function normalizePhone(value: string): string {
  return value.replace(/\\D/g, '');
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok');
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  try {
    // Daraja cannot attach custom auth headers. Validate a random token unique
    // to this transaction; only its hash is persisted in the database.
    const suppliedToken = new URL(req.url).searchParams.get('token') ?? '';
    if (suppliedToken.length < 48 || suppliedToken.length > 200) return json({ error: 'unauthorized' }, 401);

    const contentLength = Number.parseInt(req.headers.get('content-length') ?? '0', 10);
    if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) return json({ error: 'body_too_large' }, 400);
    const rawText = await req.text().catch(() => null);
    if (rawText === null || new TextEncoder().encode(rawText).length > MAX_BODY_BYTES) return json({ error: 'invalid_callback' }, 400);

    let payload: { Body?: { stkCallback?: StkCallback } };
    try { payload = JSON.parse(rawText); } catch { return json({ error: 'invalid_callback' }, 400); }

    const stk = payload?.Body?.stkCallback;
    const checkout = typeof stk?.CheckoutRequestID === 'string' ? stk.CheckoutRequestID.trim() : '';
    const code = stk?.ResultCode;
    if (!checkout || typeof code !== 'number') return json({ error: 'invalid_callback' }, 400);

    const { data: tx, error: lookupError } = await supabase
      .from('reclass_paybill_transactions')
      .select('id,status,amount,phone,student_id,obligation_id,checkout_id,callback_token_hash')
      .eq('checkout_id', checkout)
      .maybeSingle();
    if (lookupError) {
      console.error('[reclass-mpesa-callback] transaction lookup failed:', lookupError.message);
      return json({ error: 'internal_error' }, 500);
    }
    if (!tx?.callback_token_hash) return json({ error: 'transaction_not_found' }, 404);

    const suppliedHash = await sha256Hex(suppliedToken);
    if (!constantTimeEqual(suppliedHash, tx.callback_token_hash)) return json({ error: 'unauthorized' }, 401);
    if (tx.status === 'completed') return json({ ok: true, status: 'already_completed', transaction_id: tx.id });
    if (['failed', 'cancelled', 'rejected'].includes(tx.status)) return json({ ok: true, status: tx.status, transaction_id: tx.id });

    if (code !== 0) {
      const { error } = await supabase.rpc('fail_reclass_paybill_transaction', {
        p_transaction_id: tx.id,
        p_reason: String(stk?.ResultDesc ?? 'M-Pesa STK failed').slice(0, 500),
      });
      if (error && !/terminal|failed|cancelled|rejected/i.test(error.message)) {
        console.error('[reclass-mpesa-callback] failure transition failed:', error.message);
        return json({ error: 'internal_error' }, 500);
      }
      return json({ ok: true, status: 'failed', transaction_id: tx.id });
    }

    const receipt = metadataValue(stk, 'MpesaReceiptNumber');
    const amountValue = metadataValue(stk, 'Amount');
    const phoneValue = metadataValue(stk, 'PhoneNumber');
    const amount = typeof amountValue === 'number' ? amountValue : Number(amountValue);
    const phone = phoneValue === null ? '' : String(phoneValue);
    if (typeof receipt !== 'string' || !receipt.trim() || !Number.isFinite(amount)) {
      return json({ error: 'incomplete_callback' }, 400);
    }
    if (amount !== Number(tx.amount)) return json({ error: 'amount_mismatch' }, 409);
    if (!phone || normalizePhone(phone) !== normalizePhone(tx.phone)) return json({ error: 'phone_mismatch' }, 409);

    const { data, error } = await supabase.rpc('reconcile_reclass_paybill_transaction', {
      p_transaction_id: tx.id,
      p_checkout_id: checkout,
      p_mpesa_receipt: receipt.trim(),
      p_amount: amount,
      p_phone: phone,
      p_student_id: tx.student_id,
      p_obligation_id: tx.obligation_id,
    });
    if (error) {
      console.error('[reclass-mpesa-callback] reconciliation failed:', error.message);
      return json({ error: 'internal_error' }, 500);
    }
    return json({ ok: true, status: data?.status ?? 'completed', transaction: data });
  } catch (error) {
    console.error('[reclass-mpesa-callback] unexpected error:', error instanceof Error ? error.message : String(error));
    return json({ error: 'internal_error' }, 500);
  }
});
