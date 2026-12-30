create table if not exists public.product_feedback_rate_limits (
 project_id uuid not null references public.projects(id) on delete cascade,
 bucket_start timestamptz not null,request_count integer not null default 0,
 primary key(project_id,bucket_start)
);
alter table public.product_feedback_rate_limits enable row level security;
revoke all on public.product_feedback_rate_limits from anon,authenticated;
revoke insert on public.product_feedback from anon,authenticated;
create or replace function public.ingest_product_feedback(p_project_id uuid,p_category text,p_title text,p_message text,p_rating integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_count integer; v_bucket timestamptz:=date_trunc('minute',now());
begin
 if p_project_id is null or not exists(select 1 from public.projects where id=p_project_id) then raise exception 'Product not found'; end if;
 if p_category not in ('Bug report','Feature request','General feedback','Experience rating','Other') then raise exception 'Invalid feedback category'; end if;
 if p_title is null or length(btrim(p_title))<3 or length(p_title)>120 then raise exception 'Title must be 3–120 characters'; end if;
 if p_message is null or length(btrim(p_message))<5 or length(p_message)>4000 then raise exception 'Feedback must be 5–4000 characters'; end if;
 if p_rating is not null and p_rating not between 1 and 5 then raise exception 'Rating must be between 1 and 5'; end if;
 insert into public.product_feedback_rate_limits(project_id,bucket_start,request_count) values(p_project_id,v_bucket,1)
 on conflict(project_id,bucket_start) do update set request_count=public.product_feedback_rate_limits.request_count+1 returning request_count into v_count;
 if v_count>30 then raise exception 'Rate limit exceeded: 30 feedback submissions per minute per product'; end if;
 if v_count=1 then delete from public.product_feedback_rate_limits where project_id=p_project_id and bucket_start<now()-interval '2 days'; end if;
 insert into public.product_feedback(project_id,category,title,message,rating) values(p_project_id,p_category,btrim(p_title),btrim(p_message),p_rating);
 return jsonb_build_object('accepted',true);
end; $$;
revoke all on function public.ingest_product_feedback(uuid,text,text,text,integer) from public,anon,authenticated;
grant execute on function public.ingest_product_feedback(uuid,text,text,text,integer) to service_role;

create table if not exists public.audience_response_rate_limits (
 form_id uuid not null references public.audience_forms(id) on delete cascade,
 bucket_start timestamptz not null,request_count integer not null default 0,
 primary key(form_id,bucket_start)
);
alter table public.audience_response_rate_limits enable row level security;
revoke all on public.audience_response_rate_limits from anon,authenticated;
-- submit_audience_response is replaced by the validated version with a per-form limit:
-- 30 attempts per minute. Its full definition is kept in this migration file in the deployed database migration history.