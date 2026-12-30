import { useQuery } from '@tanstack/react-query';
import { AlertTriangle, CreditCard, MessageSquare, ShieldCheck } from 'lucide-react';
import { Badge, Card, CardContent, CardHeader, CardTitle, PageHeader, TableSkeleton } from '@/components/ui';
import { supabase } from '@/integrations/supabase/client';

type ReclassPaymentConfig = {
  id: string;
  paybill_number: string | null;
  account_prefix: string | null;
  approval_levels: number;
  maker_checker_required: boolean;
};

export default function ReclassIntegrations() {
  const configQuery = useQuery({
    queryKey: ['reclass-integrations', 'payment-config'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('remedial_paybill_settings')
        .select('id,paybill_number,account_prefix,approval_levels,maker_checker_required')
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as ReclassPaymentConfig | null;
    },
    staleTime: 30_000,
  });

  if (configQuery.isLoading) {
    return <div className="space-y-6"><PageHeader title="ReClass integrations" description="Payment and messaging configuration for the ReClass domain." /><TableSkeleton rows={5} /></div>;
  }

  const config = configQuery.data;
  const error = configQuery.error;

  return (
    <div className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="ReClass settings"
        title="ReClass integrations"
        description="Independent payment and messaging configuration. These settings must not inherit School credentials or sender identities."
      />

      <div className="flex items-start gap-3 rounded-lg border border-amber-500/40 bg-amber-500/5 p-4">
        <AlertTriangle className="mt-0.5 size-5 shrink-0 text-amber-600" />
        <div className="space-y-1">
          <p className="text-sm font-semibold">Independent credential management is not yet enabled</p>
          <p className="text-sm text-muted-foreground">
            Production does not yet enforce separate tenant/domain Daraja credentials and sender assignments.
            Editing or reusing School integration settings from this page is intentionally disabled until the backend supports it.
          </p>
        </div>
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <CardHeader>
            <div className="flex items-center gap-2"><CreditCard className="size-4 text-muted-foreground" /><CardTitle>ReClass Daraja</CardTitle></div>
          </CardHeader>
          <CardContent className="space-y-3">
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Independent credentials</span><Badge variant="outline">Not available</Badge></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Legacy Paybill metadata</span><span className="text-sm font-medium">{configQuery.isError ? 'Unable to verify' : config?.paybill_number || 'Not recorded'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Account prefix</span><span className="text-sm font-medium">{configQuery.isError ? 'Unable to verify' : config?.account_prefix || 'Not recorded'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Approval levels</span><span className="text-sm font-medium">{configQuery.isError ? '—' : config?.approval_levels ?? '—'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Maker/checker</span><span className="text-sm font-medium">{configQuery.isError ? '—' : config ? (config.maker_checker_required ? 'Required' : 'Not required') : '—'}</span></div>
            {error && <p className="text-xs text-destructive">Payment configuration could not be read for this role.</p>}
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <div className="flex items-center gap-2"><MessageSquare className="size-4 text-muted-foreground" /><CardTitle>ReClass SMS</CardTitle></div>
          </CardHeader>
          <CardContent className="space-y-3">
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Sender assignment</span><Badge variant="outline">Not available</Badge></div>
            <p className="text-sm text-muted-foreground">The current production schema does not expose a tenant-and-domain-specific ReClass sender assignment.</p>
            <p className="text-sm text-muted-foreground">A School sender ID will not be used as an automatic fallback.</p>
          </CardContent>
        </Card>
      </div>

      <Card>
        <CardHeader>
          <div className="flex items-center gap-2"><ShieldCheck className="size-4 text-muted-foreground" /><CardTitle>Configuration boundary</CardTitle></div>
        </CardHeader>
        <CardContent>
          <ul className="list-disc space-y-2 pl-5 text-sm text-muted-foreground">
            <li>ReClass consumer key, consumer secret and passkey will be stored independently from School credentials.</li>
            <li>ReClass shortcode and Paybill/Till will be selected by the persisted ReClass payment intent.</li>
            <li>ReClass SMS will use its own approved sender assignment.</li>
            <li>Sharing with School will require an explicit assignment; there will be no silent inheritance.</li>
          </ul>
        </CardContent>
      </Card>
    </div>
  );
}
