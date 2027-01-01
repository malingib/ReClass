-- Bootstrap role helper required by the policies in this migration.
-- This definition is later retained and permission-scoped by the following
-- Phase 2E RPC privilege migration.
create or replace function public.current_user_has_role(p_role text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.user_roles ur
    where ur.user_id = auth.uid()
      and ur.role = p_role
  );
$$;

-- Compatibility permission helpers required by later historical RLS migrations.
-- This is deliberately a legacy single-school role map so clean replay remains
-- deterministic. The approved tenant migration must replace these checks with
-- tenant-membership + domain-scoped permission resolution before SaaS rollout.
create or replace function public.current_user_has_permission(p_permission text)
returns boolean
language sql
stable
security definer
set search_path = public
as $permission$
  select exists (
    select 1
    from public.user_roles ur
    where ur.user_id = auth.uid()
      and case p_permission
        when 'platform.tenants.view' then ur.role = 'super_admin'
        when 'platform.tenants.manage' then ur.role = 'super_admin'
        when 'platform.integrations.view' then ur.role = 'super_admin'
        when 'platform.integrations.manage' then ur.role = 'super_admin'
        when 'platform.audit.view' then ur.role = 'super_admin'
        when 'platform.support.manage' then ur.role = 'super_admin'
        when 'school.finance.view' then ur.role in ('school_admin','principal','bursar','payroll')
        when 'school.finance.manage' then ur.role in ('school_admin','bursar')
        when 'school.finance.approve' then ur.role = 'bursar'
        when 'school.finance.reconcile' then ur.role = 'bursar'
        when 'school.finance.report' then ur.role in ('school_admin','principal','bursar','payroll')
        when 'reclass.programme.view' then ur.role in ('remedial_teacher','reclass_chair','reclass_secretary','reclass_treasurer','reclass_member')
        when 'reclass.programme.manage' then ur.role in ('remedial_teacher','reclass_chair')
        when 'reclass.teaching.view' then ur.role in ('remedial_teacher','reclass_chair','reclass_secretary','reclass_treasurer','reclass_member')
        when 'reclass.teaching.manage' then ur.role = 'remedial_teacher'
        when 'reclass.attendance.view' then ur.role in ('remedial_teacher','reclass_chair','reclass_secretary','reclass_treasurer','reclass_member')
        when 'reclass.attendance.manage' then ur.role in ('remedial_teacher','reclass_chair')
        when 'reclass.committee.view' then ur.role in ('reclass_chair','reclass_secretary','reclass_treasurer','reclass_member')
        when 'reclass.committee.manage' then ur.role in ('reclass_chair','reclass_secretary')
        when 'reclass.finance.view' then ur.role in ('reclass_chair','reclass_treasurer')
        when 'reclass.finance.manage' then ur.role = 'reclass_treasurer'
        when 'reclass.finance.approve' then ur.role = 'reclass_chair'
        when 'reclass.finance.reconcile' then ur.role = 'reclass_treasurer'
        when 'reclass.finance.report' then ur.role in ('reclass_chair','reclass_treasurer')
        when 'reclass.payments.view' then ur.role in ('reclass_chair','reclass_treasurer')
        when 'reclass.payments.manage' then ur.role = 'reclass_treasurer'
        when 'reclass.reports.view' then ur.role in ('reclass_chair','reclass_secretary','reclass_treasurer','reclass_member')
        when 'users.manage' then ur.role = 'school_admin'
        when 'settings.manage' then ur.role = 'school_admin'
        when 'audit.view' then ur.role in ('school_admin','principal')
        else false
      end
  );
$permission$;

create or replace function public.current_user_has_any_permission(p_permissions text[])
returns boolean
language sql
stable
security definer
set search_path = public
as $any_permission$
  select coalesce(bool_or(public.current_user_has_permission(permission_code)), false)
  from unnest(coalesce(p_permissions, array[]::text[])) as permission_code;
$any_permission$;

create or replace function public.current_user_is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $staff$
  select exists (
    select 1 from public.user_roles ur
    where ur.user_id = auth.uid()
      and ur.role <> 'parent'
  );
$staff$;

revoke all on function public.current_user_has_permission(text) from public, anon;
grant execute on function public.current_user_has_permission(text) to authenticated;
revoke all on function public.current_user_has_any_permission(text[]) from public, anon;
grant execute on function public.current_user_has_any_permission(text[]) to authenticated;
revoke all on function public.current_user_is_staff() from public, anon;
grant execute on function public.current_user_is_staff() to authenticated;

-- Phase 2E: ReClass database authorization hardening
-- Bootstrap helpers are defined before policies reference them. Later
-- assignment-aware migrations replace these definitions with the stricter
-- ReClass permission model.
create or replace function public.can_view_reclass_committee()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_has_role('super_admin')
      or public.current_user_has_role('school_admin')
      or public.current_user_has_role('principal');
$$;

create or replace function public.can_manage_reclass_committee()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_has_role('super_admin')
      or public.current_user_has_role('school_admin')
      or public.current_user_has_role('principal');
$$;

revoke all on function public.can_view_reclass_committee() from public;
grant execute on function public.can_view_reclass_committee() to authenticated;
revoke all on function public.can_manage_reclass_committee() from public;
grant execute on function public.can_manage_reclass_committee() to authenticated;

alter table public.reclass_committee_roles enable row level security;
alter table public.reclass_committee_assignments enable row level security;
alter table public.reclass_committee_rights enable row level security;
alter table public.reclass_fee_definition enable row level security;
alter table public.reclass_obligations enable row level security;
alter table public.remedial_committee_members enable row level security;
alter table public.remedial_committee_role_definitions enable row level security;
alter table public.remedial_committee_role_assignments enable row level security;
alter table public.remedial_committee_rights enable row level security;
alter table public.remedial_paybill_operators enable row level security;
alter table public.remedial_paybill_settings enable row level security;

create policy reclass_committee_roles_view on public.reclass_committee_roles for select to authenticated using (public.can_view_reclass_committee());
create policy reclass_committee_roles_manage on public.reclass_committee_roles for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy reclass_committee_assignments_view on public.reclass_committee_assignments for select to authenticated using (public.can_view_reclass_committee());
create policy reclass_committee_assignments_manage on public.reclass_committee_assignments for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy reclass_committee_rights_view on public.reclass_committee_rights for select to authenticated using (public.can_view_reclass_committee());
create policy reclass_committee_rights_manage on public.reclass_committee_rights for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy reclass_fee_definition_view on public.reclass_fee_definition for select to authenticated using (public.can_view_reclass_committee());
create policy reclass_fee_definition_manage on public.reclass_fee_definition for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy reclass_obligations_staff_view on public.reclass_obligations for select to authenticated using (public.can_view_reclass_committee());
create policy reclass_obligations_parent_view on public.reclass_obligations for select to authenticated using (exists (select 1 from public.guardians_link gl join public.parents p on p.id=gl.parent_id where gl.student_id=reclass_obligations.student_id and p.profile_id=auth.uid() and p.deleted_at is null));
create policy reclass_obligations_manage on public.reclass_obligations for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_committee_members_view on public.remedial_committee_members for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_committee_members_manage on public.remedial_committee_members for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_committee_role_definitions_view on public.remedial_committee_role_definitions for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_committee_role_definitions_manage on public.remedial_committee_role_definitions for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_committee_role_assignments_view on public.remedial_committee_role_assignments for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_committee_role_assignments_manage on public.remedial_committee_role_assignments for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_committee_rights_view on public.remedial_committee_rights for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_committee_rights_manage on public.remedial_committee_rights for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_paybill_operators_view on public.remedial_paybill_operators for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_paybill_operators_manage on public.remedial_paybill_operators for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());
create policy remedial_paybill_settings_view on public.remedial_paybill_settings for select to authenticated using (public.can_view_reclass_committee());
create policy remedial_paybill_settings_manage on public.remedial_paybill_settings for all to authenticated using (public.can_manage_reclass_committee()) with check (public.can_manage_reclass_committee());

-- These helpers existed in some deployed snapshots but are not all created
-- by the clean migration chain. Harden each one when present; do not make a
-- clean replay depend on legacy functions that are not part of this schema.
do $function_hardening$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.set_lesson_updated_at()',
    'public.validate_lesson_context()',
    'public.get_dashboard_counts(uuid,date,date)',
    'public.get_attendance_overview(uuid,date,date)',
    'public.create_optimized_dashboard_counts_function()',
    'public.create_optimized_attendance_function()',
    'public.create_sis_stats_view()',
    'public.remedial_paybill_governance_status(uuid)',
    'public.validate_reclass_committee_role_assignment(uuid,uuid,uuid)',
    'public.validate_reclass_paybill_role_operator(uuid,uuid,text,smallint)',
    'public.validate_remedial_paybill_operator(uuid,uuid,text,smallint)'
  ]
  loop
    if to_regprocedure(function_signature) is not null then
      execute format(
        'alter function %s set search_path = public',
        to_regprocedure(function_signature)
      );
    else
      raise notice 'Skipping search_path hardening for absent legacy function %', function_signature;
    end if;
  end loop;
end;
$function_hardening$;
