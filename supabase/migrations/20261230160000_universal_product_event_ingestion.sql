create table if not exists public.product_api_keys (
 project_id uuid primary key references public.projects(id) on delete cascade,
 key_hash text not null unique,key_prefix text not null,created_by uuid not null,
 created_at timestamptz not null default now(),revoked_at timestamptz
);
create table if not exists public.product_event_rate_limits (
 project_id uuid not null references public.projects(id) on delete cascade,
 bucket_start timestamptz not null,request_count integer not null default 0,
 primary key(project_id,bucket_start)
);
alter table public.product_api_keys enable row level security;
alter table public.product_event_rate_limits enable row level security;
revoke all on public.product_api_keys from anon,authenticated;
revoke all on public.product_event_rate_limits from anon,authenticated;
create or replace function public.rotate_product_api_key(p_project_id uuid,p_key_hash text,p_key_prefix text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid();
begin
 if v_uid is null then raise exception 'Authentication required'; end if;
 if p_key_hash is null or length(p_key_hash)<>64 or p_key_hash !~ '^[a-f0-9]{64}$' then raise exception 'Invalid key hash'; end if;
 if p_key_prefix is null or length(p_key_prefix)<8 or length(p_key_prefix)>24 then raise exception 'Invalid key prefix'; end if;
 if not exists(select 1 from public.projects p where p.id=p_project_id and (p.user_id=v_uid or exists(select 1 from public.project_members pm where pm.project_id=p.id and pm.user_id=v_uid and lower(pm.role)='owner'))) then raise exception 'Only the product owner can manage its API key'; end if;
 insert into public.product_api_keys(project_id,key_hash,key_prefix,created_by,created_at,revoked_at) values(p_project_id,p_key_hash,p_key_prefix,v_uid,now(),null)
 on conflict(project_id) do update set key_hash=excluded.key_hash,key_prefix=excluded.key_prefix,created_by=excluded.created_by,created_at=now(),revoked_at=null;
 return jsonb_build_object('success',true,'key_prefix',p_key_prefix,'created_at',now());
end; $$;
revoke all on function public.rotate_product_api_key(uuid,text,text) from public,anon;
grant execute on function public.rotate_product_api_key(uuid,text,text) to authenticated;
create or replace function public.revoke_product_api_key(p_project_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid();
begin
 if v_uid is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.projects p where p.id=p_project_id and (p.user_id=v_uid or exists(select 1 from public.project_members pm where pm.project_id=p.id and pm.user_id=v_uid and lower(pm.role)='owner'))) then raise exception 'Only the product owner can revoke its API key'; end if;
 update public.product_api_keys set revoked_at=now() where project_id=p_project_id and revoked_at is null;
 return found;
end; $$;
revoke all on function public.revoke_product_api_key(uuid) from public,anon;
grant execute on function public.revoke_product_api_key(uuid) to authenticated;
create or replace function public.ingest_product_event(p_key_hash text,p_visitor_id uuid,p_event_name text,p_page_path text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_project_id uuid; v_bucket timestamptz:=date_trunc('minute',now()); v_count integer;
begin
 if p_key_hash is null or length(p_key_hash)<>64 or p_key_hash !~ '^[a-f0-9]{64}$' then raise exception 'Invalid API key'; end if;
 if p_visitor_id is null then raise exception 'visitor_id is required'; end if;
 if p_event_name is null or length(trim(p_event_name))<1 or length(p_event_name)>80 or p_event_name !~ '^[A-Za-z0-9_.:-]+$' then raise exception 'Invalid event_name'; end if;
 if p_page_path is not null and length(p_page_path)>500 then raise exception 'page_path is too long'; end if;
 select k.project_id into v_project_id from public.product_api_keys k where k.key_hash=p_key_hash and k.revoked_at is null;
 if v_project_id is null then raise exception 'Invalid or revoked API key'; end if;
 insert into public.product_event_rate_limits(project_id,bucket_start,request_count) values(v_project_id,v_bucket,1)
 on conflict(project_id,bucket_start) do update set request_count=public.product_event_rate_limits.request_count+1 returning request_count into v_count;
 if v_count>120 then raise exception 'Rate limit exceeded: 120 events per minute per product'; end if;
 insert into public.product_events(project_id,visitor_id,event_name,page_path) values(v_project_id,p_visitor_id,p_event_name,nullif(p_page_path,''));
 return jsonb_build_object('accepted',true);
end; $$;
revoke all on function public.ingest_product_event(text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.ingest_product_event(text,uuid,text,text) to service_role;