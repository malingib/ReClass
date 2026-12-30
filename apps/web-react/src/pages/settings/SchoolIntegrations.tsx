import { useQuery } from '@tanstack/react-query';
import { AlertTriangle, CreditCard, MessageSquare, ShieldCheck } from 'lucide-react';
import { Badge, Card, CardContent, CardHeader, CardTitle, PageHeader, TableSkeleton } from '@/components/ui';
import { supabase } from '@/integrations/supabase/client';

type SchoolIntegrationSnapshot = {
  id: number;
  name: string | null;
  school_payment_channel: string | null;
  mpesa_shortcode: string | null;
  mpesa_paybill: string | null;
  sms_sender_id: string | null;
};

export default function SchoolIntegrations() {
  const query = useQuery({
    queryKey: ['school-integrations', 'legacy-metadata'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('school_settings')
        .select('id,name,school_payment_channel,mpesa_shortcode,mpesa_paybill,sms_sender_id')
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as SchoolIntegrationSnapshot | null;
    },
    staleTime: 30_000,
  });

  if (query.isLoading) {
    return <div className="space-y-6"><PageHeader title="School integrations" description="School-domain payment and messaging configuration." /><TableSkeleton rows={5} /></div>;
  }

  const school = query.data;

  return (
    <div className="max-w-4xl space-y-6">
      <PageHeader
        eyebrow="School settings"
        title="School integrations"
        description={school?.name ? `Payment and messaging configuration for ${school.name}.` : 'Payment and messaging configuration for the School domain.'}
      />

      <div className="flex items-start gap-3 rounded-lg border border-amber-500/40 bg-amber-500/5 p-4">
        <AlertTriangle className="mt-0.5 size-5 shrink-0 text-amber-600" />
        <div className="space-y-1">
          <p className="text-sm font-semibold">Independent credential management is not yet enabled</p>
          <p className="text-sm text-muted-foreground">
            Production still uses the legacy single-school integration schema. This page is read-only: it does not edit credentials,
            activate providers or change sender routing.
          </p>
        </div>
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <CardHeader>
            <div className="flex items-center gap-2"><CreditCard className="size-4 text-muted-foreground" /><CardTitle>School Daraja</CardTitle></div>
          </CardHeader>
          <CardContent className="space-y-3">
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Payment channel</span><Badge variant="outline">{query.isError ? 'Unable to verify' : school?.school_payment_channel || 'Not selected'}</Badge></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Shortcode</span><span className="text-sm font-medium">{query.isError ? 'Unable to verify' : school?.mpesa_shortcode || 'Not recorded'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Paybill / Till</span><span className="text-sm font-medium">{query.isError ? 'Unable to verify' : school?.mpesa_paybill || 'Not recorded'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Tenant-scoped credentials</span><Badge variant="outline">Not available</Badge></div>
            <p className="text-xs text-muted-foreground">The values above are legacy School settings, not proof of an independently tested Daraja credential.</p>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <div className="flex items-center gap-2"><MessageSquare className="size-4 text-muted-foreground" /><CardTitle>School SMS</CardTitle></div>
          </CardHeader>
          <CardContent className="space-y-3">
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Legacy sender value</span><span className="text-sm font-medium">{query.isError ? 'Unable to verify' : school?.sms_sender_id || 'Not recorded'}</span></div>
            <div className="flex items-center justify-between gap-3"><span className="text-sm text-muted-foreground">Domain sender assignment</span><Badge variant="outline">Not available</Badge></div>
            <p className="text-sm text-muted-foreground">Sender approval and provider routing cannot yet be verified independently for this tenant and domain.</p>
            <p className="text-sm text-muted-foreground">The School sender will not be treated as a ReClass sender automatically.</p>
          </CardContent>
        </Card>
      </div>

      <Card>
        <CardHeader>
          <div className="flex items-center gap-2"><ShieldCheck className="size-4 text-muted-foreground" /><CardTitle>Configuration boundary</CardTitle></div>
        </CardHeader>
        <CardContent>
          <ul className="list-disc space-y-2 pl-5 text-sm text-muted-foreground">
            <li>School Daraja credentials and payment account will be scoped to the selected tenant and School domain.</li>
            <li>School SMS uses its own approved sender assignment.</li>
            <li>ReClass credentials and sender identity are configured separately.</li>
            <li>Any cross-domain sharing requires an explicit, audited assignment.</li>
          </ul>
        </CardContent>
      </Card>

      {query.isError && <p className="text-xs text-destructive">School integration metadata could not be loaded for this account.</p>}
    </div>
  );
}
