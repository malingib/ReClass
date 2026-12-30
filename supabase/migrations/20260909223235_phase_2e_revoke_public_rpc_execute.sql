-- Harden the RPCs that exist at this point in the migration chain.
-- Some helpers are introduced by later migrations; referencing them directly
-- here breaks clean database replay. Missing helpers are hardened by the
-- migration that creates them (and the final RPC audit).
do $rpc_grants$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.claim_notifications(integer)',
    'public.current_user_has_any_permission(text[])',
    'public.current_user_has_permission(text)',
    'public.current_user_has_role(text)',
    'public.current_user_is_staff()',
    'public.next_payment_receipt_number()',
    'public.appoint_reclass_committee_member(uuid,uuid,date,date,text)',
    'public.end_reclass_committee_assignment(uuid,date)',
    'public.can_manage_reclass_committee()',
    'public.can_view_reclass_committee()'
  ]
  loop
    if to_regprocedure(function_signature) is not null then
      execute format('revoke execute on function %s from public', to_regprocedure(function_signature));
      execute format('revoke execute on function %s from anon', to_regprocedure(function_signature));
    else
      raise notice 'Skipping RPC hardening until function exists: %', function_signature;
    end if;
  end loop;

  -- Authenticated application RPCs. Queue claiming is intentionally excluded:
  -- it is an internal worker operation and must remain service-role only.
  foreach function_signature in array array[
    'public.current_user_has_any_permission(text[])',
    'public.current_user_has_permission(text)',
    'public.current_user_has_role(text)',
    'public.current_user_is_staff()',
    'public.next_payment_receipt_number()',
    'public.appoint_reclass_committee_member(uuid,uuid,date,date,text)',
    'public.end_reclass_committee_assignment(uuid,date)',
    'public.can_manage_reclass_committee()',
    'public.can_view_reclass_committee()'
  ]
  loop
    if to_regprocedure(function_signature) is not null then
      execute format('grant execute on function %s to authenticated', to_regprocedure(function_signature));
    end if;
  end loop;

  if to_regprocedure('public.claim_notifications(integer)') is not null then
    execute 'grant execute on function public.claim_notifications(integer) to service_role';
  end if;
end;
$rpc_grants$;
