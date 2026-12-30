import { useQuery } from '@tanstack/react-query';
import { AlertTriangle, Building2, CheckCircle2, CreditCard, MessageSquare, ShieldCheck } from 'lucide-react';
import { DataTable } from '@/components/DataTable';
import { Badge, Card, CardContent, CardHeader, CardTitle, PageHeader, TableSkeleton } from '@/components/ui';
import { supabase } from '@/integrations/supabase/client';

type SchoolSnapshot = {
  id: number;
  name: string | null;
  school_payment_channel: string | null;
  remedial_payment_channel: string | null;
  sms_sender_id: string | null;
  mpesa_shortcode: string | null;
  mpesa_paybill: string | null;
};

type CredentialSnapshot = {
  id: string;
  provider: string;
  scope: string;
  purpose: string;
  environment: string;
  label: string;
  is_active: boolean;
  test_status: string | null;
  last_tested_at: string | null;
};

type RemedialPaymentSnapshot = {
  id: string;
  paybill_number: string | null;
  account_prefix: string | null;
  approval_levels: number;
};

function State({ ready, children }: { ready: boolean; children: React.ReactNode }) {
  return <Badge variant={ready ? 'success' : 'outline'}>{children}</Badge>;
}

function IntegrationCard({
  title,
  description,
  status,
  detail,
  icon: Icon,
}: {
  title: string;
  description: string;
  status: React.ReactNode;
  detail: string;
  icon: React.ComponentType<{ className?: string }>;
}) {
  return (
    <Card>
      <CardContent className="flex gap-3 p-4">
        <div className="mt-0.5 rounded-md border p-2"><Icon className="size-4 text-muted-foreground" /></div>
        <div className="min-w-0 flex-1 space-y-1">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className="text-sm font-semibold">{title}</p>
            {status}
          </div>
          <p className="text-xs text-muted-foreground">{description}</p>
          <p className="text-sm">{detail}</p>
        </div>
      </CardContent>
    </Card>
  );
}

export default function PlatformConsole() {
  const schoolQuery = useQuery({
    queryKey: ['platform-console', 'school-snapshot'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('school_settings')
        .select('id,name,school_payment_channel,remedial_payment_channel,sms_sender_id,mpesa_shortcode,mpesa_paybill')
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as SchoolSnapshot | null;
    },
    staleTime: 30_000,
  });

  const credentialsQuery = useQuery({
    queryKey: ['platform-console', 'credential-inventory'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('credentials')
        .select('id,provider,scope,purpose,environment,label,is_active,test_status,last_tested_at')
        .order('provider');
      if (error) throw error;
      return (data ?? []) as CredentialSnapshot[];
    },
    staleTime: 30_000,
  });

  const remedialQuery = useQuery({
    queryKey: ['platform-console', 'reclass-payment-config'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('remedial_paybill_settings')
        .select('id,paybill_number,account_prefix,approval_levels')
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as RemedialPaymentSnapshot | null;
    },
    staleTime: 30_000,
  });

  const loading = schoolQuery.isLoading || credentialsQuery.isLoading || remedialQuery.isLoading;
  const school = schoolQuery.data;
  const credentials = credentialsQuery.data ?? [];
  const mpesaCredentials = credentials.filter((item) => item.provider === 'mpesa');
  const platformScoped = credentials.filter((item) => item.scope === 'platform');
  const schoolDarajaConfigured = Boolean(school?.mpesa_shortcode || school?.mpesa_paybill) &&
    mpesaCredentials.some((item) => item.scope !== 'platform' && item.is_active);
  const reclassDarajaConfigured = Boolean(remedialQuery.data?.paybill_number) &&
    mpesaCredentials.some((item) => item.scope === 'reclass' && item.is_active);
  const credentialsSummary = credentialsQuery.isError ? 'Unavailable' : `${platformScoped.length} platform-scoped`;

  if (loading) {
    return <div className="space-y-6"><PageHeader title="Platform administration" description="Deployment, tenant and integration oversight." /><TableSkeleton rows={7} /></div>;
  }

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Platform control plane"
        title="Platform administration"
        description="Current deployment scope, integration inventory and multi-tenant readiness."
      />

      <div className="flex items-start gap-3 rounded-lg border border-amber-500/40 bg-amber-500/5 p-4">
        <AlertTriangle className="mt-0.5 size-5 shrink-0 text-amber-600" />
        <div className="space-y-1">
          <p className="text-sm font-semibold">Multi-tenant onboarding is not yet enabled</p>
          <p className="text-sm text-muted-foreground">
            Production is still using the existing single-school schema. Do not onboard another school until tenant ownership,
            membership authorization and row-level isolation have been implemented and verified.
          </p>
        </div>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        <Card>
          <CardContent className="space-y-2 p-4">
            <div className="flex items-center justify-between"><Building2 className="size-4 text-muted-foreground" /><Badge variant="outline">Current deployment</Badge></div>
            <p className="text-lg font-semibold">{school?.name ?? 'School record unavailable'}</p>
            <p className="text-xs text-muted-foreground">Existing school configuration · record {school?.id ?? '—'}</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="space-y-2 p-4">
            <div className="flex items-center justify-between"><ShieldCheck className="size-4 text-muted-foreground" /><Badge variant="outline">Not enabled</Badge></div>
            <p className="text-lg font-semibold">Tenant isolation</p>
            <p className="text-xs text-muted-foreground">Tenant registry and tenant-scoped RLS are not deployed.</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="space-y-2 p-4">
            <div className="flex items-center justify-between"><CreditCard className="size-4 text-muted-foreground" /><Badge variant="outline">{credentialsSummary}</Badge></div>
            <p className="text-lg font-semibold">Credential inventory</p>
            <p className="text-xs text-muted-foreground">Metadata only. Secret values are never read or displayed here.</p>
          </CardContent>
        </Card>
      </div>

      <section className="space-y-3">
        <div>
          <h2 className="text-base font-semibold">Independent domain integrations</h2>
          <p className="text-sm text-muted-foreground">School and ReClass must each have their own Daraja credentials, payment account and SMS sender assignment. Sharing is explicit and optional.</p>
        </div>
        <div className="grid gap-3 lg:grid-cols-2">
          <IntegrationCard
            title="School · Daraja"
            description="School-fee collection credentials and Paybill/Till."
            status={<State ready={schoolDarajaConfigured}>{schoolQuery.isError || credentialsQuery.isError ? 'Unable to verify' : schoolDarajaConfigured ? 'Configured' : 'Not independently configured'}</State>}
            detail={schoolQuery.isError || credentialsQuery.isError
              ? 'School Daraja configuration metadata could not be read.'
              : school?.school_payment_channel === 'mpesa'
                ? `M-Pesa selected · shortcode ${school?.mpesa_shortcode || 'not set'} · Paybill ${school?.mpesa_paybill || 'not set'}`
                : `Current school collection channel: ${school?.school_payment_channel ?? 'not set'}`}
            icon={CreditCard}
          />
          <IntegrationCard
            title="ReClass · Daraja"
            description="ReClass fee collection credentials and its separate Paybill/Till."
            status={<State ready={reclassDarajaConfigured}>{remedialQuery.isError || credentialsQuery.isError ? 'Unable to verify' : reclassDarajaConfigured ? 'Configured' : 'Not independently configured'}</State>}
            detail={remedialQuery.isError || credentialsQuery.isError
              ? 'ReClass Daraja configuration metadata could not be read.'
              : remedialQuery.data?.paybill_number
                ? `ReClass Paybill ${remedialQuery.data.paybill_number} · account prefix ${remedialQuery.data.account_prefix || 'not set'}`
                : 'No separate ReClass Paybill configuration is currently recorded.'}
            icon={CreditCard}
          />
          <IntegrationCard
            title="School · SMS sender"
            description="Approved sender identity for school communications."
            status={<State ready={Boolean(school?.sms_sender_id)}>{schoolQuery.isError ? 'Unable to verify' : school?.sms_sender_id ? 'Sender recorded' : 'Not configured'}</State>}
            detail={schoolQuery.isError ? 'School sender configuration could not be read.' : school?.sms_sender_id || 'No school sender ID recorded.'}
            icon={MessageSquare}
          />
          <IntegrationCard
            title="ReClass · SMS sender"
            description="Separate approved sender identity for ReClass communications."
            status={<State ready={false}>Not independently configured</State>}
            detail="No ReClass-specific sender assignment exists in the current production schema."
            icon={MessageSquare}
          />
        </div>
      </section>

      <Card>
        <CardHeader>
          <CardTitle>Stored integration credential metadata</CardTitle>
          <p className="text-sm text-muted-foreground">This inventory excludes encrypted values, API keys, secrets and passkeys.</p>
        </CardHeader>
        <CardContent className="p-0">
          {credentialsQuery.isError ? (
            <p className="p-4 text-sm text-destructive">Credential metadata could not be loaded. Check platform administrator access.</p>
          ) : (
            <DataTable
              columns={['Integration', 'Scope', 'Purpose', 'Environment', 'Status', 'Test']}
              rows={credentials.map((item) => [
                item.label || item.provider,
                item.scope,
                item.purpose,
                item.environment,
                item.is_active ? 'Active' : 'Inactive',
                item.test_status ?? 'Untested',
              ])}
              empty="No integration credentials are registered."
            />
          )}
        </CardContent>
      </Card>

      {(schoolQuery.isError || remedialQuery.isError) && (
        <p className="text-xs text-muted-foreground">
          Some configuration metadata could not be loaded. The page does not expose or modify credentials.
        </p>
      )}

      <div className="flex items-start gap-2 rounded-md border p-3 text-sm text-muted-foreground">
        <CheckCircle2 className="mt-0.5 size-4 shrink-0" />
        <p>Credential editing and activation will be enabled only after backend enforcement supports separate tenant/domain scopes. This screen is read-only and cannot accidentally reuse School settings for ReClass.</p>
      </div>
    </div>
  );
}
