create or replace function public.get_product_api_key_status(p_project_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 if v_uid is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.projects p where p.id=p_project_id and (p.user_id=v_uid or exists(select 1 from public.project_members pm where pm.project_id=p.id and pm.user_id=v_uid and lower(pm.role)='owner'))) then raise exception 'Only the product owner can view API key status'; end if;
 select jsonb_build_object('key_prefix',k.key_prefix,'created_at',k.created_at,'revoked_at',k.revoked_at) into v_result from public.product_api_keys k where k.project_id=p_project_id;
 return coalesce(v_result,jsonb_build_object('key_prefix',null,'created_at',null,'revoked_at',null));
end; $$;
revoke all on function public.get_product_api_key_status(uuid) from public,anon;
grant execute on function public.get_product_api_key_status(uuid) to authenticated;