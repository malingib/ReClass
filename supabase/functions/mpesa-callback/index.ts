import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const supabaseUrl = Deno.env.get('SUPABASE_URL');
const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if (!supabaseUrl || !serviceRoleKey) throw new Error('Supabase service configuration is missing');
const supabase = createClient(supabaseUrl, serviceRoleKey);

function json(body: Record<string, unknown>, status = 200, _req?: Request): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}
function badRequest(code: string, req?: Request): Response { return json({ error: code }, 400, req); }
function internalError(req?: Request): Response { return json({ error: 'INTERNAL_ERROR' }, 500, req); }
function handleOptions(_req?: Request): Response { return new Response('ok', { status: 200 }); }
const MAX_BODY_BYTES = 10_240;

type CallbackItem = { Name?: string; Value?: string | number };
type StkCallback = {
  CheckoutRequestID?: string;
  ResultCode?: number;
  ResultDesc?: string;
  CallbackMetadata?: { Item?: CallbackItem[] };
};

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
  const item = stk.CallbackMetadata?.Item?.find((entry) => entry?.Name === name);
  return item?.Value ?? null;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return handleOptions(req);
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405, req);

  try {
    // Daraja cannot attach a custom Authorization or x-callback-secret header.
    // Each STK request therefore receives a random, checkout-bound URL token;
    // only its SHA-256 hash is stored in the database.
    const suppliedToken = new URL(req.url).searchParams.get('token') ?? '';
    if (suppliedToken.length < 48 || suppliedToken.length > 200) {
      return json({ error: 'unauthorized' }, 401, req);
    }

    const contentLength = Number.parseInt(req.headers.get('content-length') ?? '0', 10);
    if (Number.isFinite(contentLength) && contentLength > MAX_BODY_BYTES) {
      return badRequest('body_too_large', req);
    }

    const rawText = await req.text().catch(() => null);
    if (rawText === null) return badRequest('invalid_callback', req);
    if (new TextEncoder().encode(rawText).length > MAX_BODY_BYTES) {
      return badRequest('body_too_large', req);
    }

    let payload: { Body?: { stkCallback?: StkCallback } };
    try {
      payload = JSON.parse(rawText);
    } catch {
      return badRequest('invalid_callback', req);
    }

    const stk = payload?.Body?.stkCallback;
    const checkoutId = typeof stk?.CheckoutRequestID === 'string' ? stk.CheckoutRequestID.trim() : '';
    if (!checkoutId || typeof stk?.ResultCode !== 'number') {
      return badRequest('invalid_callback', req);
    }

    const { data: checkout, error: lookupError } = await supabase
      .from('checkout_requests')
      .select('id,fee_type_id,student_id,amount,phone,status,callback_token_hash')
      .eq('checkout_id', checkoutId)
      .maybeSingle();

    if (lookupError) {
      console.error('[mpesa-callback] checkout lookup failed:', lookupError.message);
      return internalError(req);
    }
    if (!checkout?.callback_token_hash) {
      return json({ error: 'checkout_not_found' }, 404, req);
    }

    const suppliedHash = await sha256Hex(suppliedToken);
    if (!constantTimeEqual(suppliedHash, checkout.callback_token_hash)) {
      return json({ error: 'unauthorized' }, 401, req);
    }

    if (checkout.status === 'completed') {
      return json({ status: 'already_reconciled' }, 200, req);
    }
    if (checkout.status === 'failed') {
      return json({ status: 'already_failed' }, 200, req);
    }

    if (stk.ResultCode !== 0) {
      const { error } = await supabase
        .from('checkout_requests')
        .update({ status: 'failed', reason: String(stk.ResultDesc ?? 'M-Pesa STK failed').slice(0, 500) })
        .eq('id', checkout.id)
        .neq('status', 'completed');
      if (error) {
        console.error('[mpesa-callback] failure transition failed:', error.message);
        return internalError(req);
      }
      return json({ status: 'failed' }, 200, req);
    }

    const amountValue = metadataValue(stk, 'Amount');
    const phoneValue = metadataValue(stk, 'PhoneNumber');
    const amount = typeof amountValue === 'number' ? amountValue : Number(amountValue);
    const phone = phoneValue === null ? '' : String(phoneValue);
    if (!Number.isFinite(amount) || amount !== Number(checkout.amount)) {
      return json({ error: 'amount_mismatch' }, 409, req);
    }

    const expectedPhone = String(checkout.phone ?? '').replace(/\\D/g, '');
    const actualPhone = phone.replace(/\\D/g, '');
    if (!expectedPhone || !actualPhone || expectedPhone !== actualPhone) {
      return json({ error: 'phone_mismatch' }, 409, req);
    }

    let domain = 'remedial';
    if (checkout.fee_type_id) {
      const { data: feeType, error: feeError } = await supabase
        .from('fee_types')
        .select('domain')
        .eq('id', checkout.fee_type_id)
        .maybeSingle();
      if (feeError) {
        console.error('[mpesa-callback] fee type lookup failed:', feeError.message);
        return internalError(req);
      }
      if (feeType?.domain === 'school' || feeType?.domain === 'remedial') domain = feeType.domain;
    }

    const { data: reconciliation, error: reconcileError } = await supabase.rpc('reconcile_payment', {
      p_checkout_id: checkoutId,
      p_amount: checkout.amount,
      p_phone: phone,
      p_student_id: checkout.student_id,
      p_fee_type_id: checkout.fee_type_id,
      p_domain: domain,
    });
    if (reconcileError || !['completed', 'duplicate'].includes(reconciliation?.status ?? '')) {
      console.error('[mpesa-callback] reconciliation failed:', reconcileError?.message ?? reconciliation?.status);
      return internalError(req);
    }

    const { data: payment, error: paymentLookupError } = await supabase
      .from('payments')
      .select('id,receipt_no')
      .eq('mpesa_checkout_id', checkoutId)
      .maybeSingle();
    if (paymentLookupError || !payment) {
      console.error('[mpesa-callback] reconciled payment lookup failed:', paymentLookupError?.message ?? 'not_found');
      return internalError(req);
    }

    const receiptNumber = payment.receipt_no
      ?? `RCP-${new Date().toISOString().slice(0, 10).replace(/-/g, '')}-${checkoutId.slice(0, 5).toUpperCase()}`;
    const { error: receiptError } = await supabase
      .from('payments')
      .update({
        student_id: checkout.student_id,
        fee_type_id: checkout.fee_type_id,
        domain,
        receipt_no: receiptNumber,
      })
      .eq('id', payment.id);
    if (receiptError) {
      console.error('[mpesa-callback] receipt update failed:', receiptError.message);
      return internalError(req);
    }

    const { error: completionError } = await supabase
      .from('checkout_requests')
      .update({ status: 'completed', reason: null })
      .eq('id', checkout.id);
    if (completionError) {
      console.error('[mpesa-callback] checkout completion failed:', completionError.message);
      return internalError(req);
    }

    await enqueueReceiptSms(payment.id, phone, Number(checkout.amount));
    return json({ status: reconciliation.status, payment_id: payment.id }, 200, req);
  } catch (error) {
    console.error('[mpesa-callback] unexpected error:', error instanceof Error ? error.message : String(error));
    return internalError(req);
  }
});

/** Enqueue an SMS receipt notification when the school toggle is enabled. */
async function enqueueReceiptSms(relatedId: string, phone: string, amount: number) {
  try {
    const { data: receiptOn, error: settingError } = await supabase.rpc('school_setting_enabled', {
      p_key: 'sms_payment_receipt',
    });
    if (settingError || !receiptOn) return;

    const externalId = `mpesa-receipt:${relatedId}`;
    const { data: existing, error: lookupError } = await supabase
      .from('notifications')
      .select('id')
      .eq('channel', 'sms')
      .eq('external_id', externalId)
      .eq('related_type', 'payment')
      .eq('related_id', relatedId)
      .maybeSingle();
    if (lookupError || existing) return;

    const { error } = await supabase.from('notifications').insert({
      related_type: 'payment',
      related_id: relatedId,
      channel: 'sms',
      external_id: externalId,
      recipient: phone,
      body: `eShule: Payment of KES ${amount} received. Receipt: ${relatedId.slice(0, 8)}`,
      status: 'queued',
    });
    if (error && error.code !== '23505') {
      console.error('[mpesa-callback] receipt SMS enqueue failed:', error.message);
    }
  } catch (error) {
    console.error('[mpesa-callback] receipt SMS enqueue failed:', error instanceof Error ? error.message : String(error));
  }
}
