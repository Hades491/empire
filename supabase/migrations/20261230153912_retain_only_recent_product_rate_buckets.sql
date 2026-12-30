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
 if v_count=1 then delete from public.product_event_rate_limits where project_id=v_project_id and bucket_start<now()-interval '2 days'; end if;
 insert into public.product_events(project_id,visitor_id,event_name,page_path) values(v_project_id,p_visitor_id,p_event_name,nullif(p_page_path,''));
 return jsonb_build_object('accepted',true);
end; $$;
revoke all on function public.ingest_product_event(text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.ingest_product_event(text,uuid,text,text) to service_role;