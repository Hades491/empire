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
CREATE OR REPLACE FUNCTION public.submit_audience_response(p_form_id uuid, p_visitor_id uuid, p_answers jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 form_row public.audience_forms%rowtype;
 response_id uuid;
 question_row record;
 answer_row jsonb;
 answer_text text;
 parsed_answer jsonb;
 question_total integer;
 rate_count integer;
 rate_bucket timestamptz:=date_trunc('minute',pg_catalog.now());
begin
 if p_form_id is null or p_visitor_id is null or p_answers is null or pg_catalog.jsonb_typeof(p_answers)<>'array' then raise exception 'Invalid response payload'; end if;
 if pg_catalog.jsonb_array_length(p_answers)>50 or pg_catalog.octet_length(p_answers::text)>300000 then raise exception 'Response payload is too large'; end if;
 select * into form_row from public.audience_forms where id=p_form_id;
 if not found then raise exception 'Form not found'; end if;
 if not form_row.is_active or form_row.expires_at<=pg_catalog.now() then raise exception 'This form is closed or its 24-hour collection window has expired'; end if;

 insert into public.audience_response_rate_limits(form_id,bucket_start,request_count) values(p_form_id,rate_bucket,1)
 on conflict(form_id,bucket_start) do update set request_count=public.audience_response_rate_limits.request_count+1 returning request_count into rate_count;
 if rate_count>30 then raise exception 'Rate limit exceeded: 30 responses per minute per form'; end if;
 if rate_count=1 then delete from public.audience_response_rate_limits where form_id=p_form_id and bucket_start<pg_catalog.now()-interval '2 days'; end if;

 select pg_catalog.count(*)::integer into question_total from public.audience_questions where form_id=p_form_id;
 if question_total<1 or question_total>50 or pg_catalog.jsonb_array_length(p_answers)<>question_total then raise exception 'The response does not match this form'; end if;
 if exists(select 1 from pg_catalog.jsonb_array_elements(p_answers) as submitted(value) where pg_catalog.jsonb_typeof(submitted.value)<>'object' or coalesce(submitted.value->>'question_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12} or pg_catalog.jsonb_typeof(submitted.value->'answer') not in ('string','null')) then raise exception 'Invalid answer format'; end if;
 if exists(select submitted.value->>'question_id' from pg_catalog.jsonb_array_elements(p_answers) as submitted(value) group by submitted.value->>'question_id' having pg_catalog.count(*)>1) then raise exception 'Duplicate question answers are not allowed'; end if;
 if exists(select 1 from pg_catalog.jsonb_array_elements(p_answers) as submitted(value) left join public.audience_questions as question_check on question_check.id=(submitted.value->>'question_id')::uuid where question_check.id is null or question_check.form_id<>p_form_id) then raise exception 'Invalid question reference'; end if;
 for question_row in select aq.* from public.audience_questions as aq where aq.form_id=p_form_id order by aq.sort_order loop
  answer_row:=null;
  select submitted.value into answer_row from pg_catalog.jsonb_array_elements(p_answers) as submitted(value) where submitted.value->>'question_id'=question_row.id::text limit 1;
  answer_text:=coalesce(answer_row->>'answer','');
  if question_row.required and pg_catalog.length(pg_catalog.btrim(answer_text))=0 then raise exception 'Please answer required question: %',question_row.label; end if;
  if question_row.answer_type='short_text' and pg_catalog.length(answer_text)>1000 then raise exception 'Short answers must be 1000 characters or fewer'; end if;
  if question_row.answer_type='paragraph' and pg_catalog.length(answer_text)>5000 then raise exception 'Paragraph answers must be 5000 characters or fewer'; end if;
  if question_row.answer_type in ('single_choice','dropdown') and answer_text<>'' and not(question_row.options ? answer_text) then raise exception 'Invalid option selected'; end if;
  if question_row.answer_type='yes_no' and answer_text<>'' and answer_text not in ('Yes','No') then raise exception 'Invalid option selected'; end if;
  if question_row.answer_type='rating' and answer_text<>'' and answer_text !~ '^[1-5] then raise exception 'Rating must be between 1 and 5'; end if;
  if question_row.answer_type='multiple_choice' then
   if answer_text='' then parsed_answer:='[]'::jsonb; else begin parsed_answer:=answer_text::jsonb; exception when others then raise exception 'Invalid multiple choice answer'; end; end if;
   if pg_catalog.jsonb_typeof(parsed_answer)<>'array' or pg_catalog.jsonb_array_length(parsed_answer)>30 then raise exception 'Invalid multiple choice answer'; end if;
   if question_row.required and pg_catalog.jsonb_array_length(parsed_answer)=0 then raise exception 'Please answer required question: %',question_row.label; end if;
   if exists(select 1 from pg_catalog.jsonb_array_elements(parsed_answer) as selected(value) where pg_catalog.jsonb_typeof(selected.value)<>'string' or not(question_row.options ? (selected.value #>> '{}'))) then raise exception 'Invalid option selected'; end if;
  end if;
 end loop;
 insert into public.audience_responses(form_id,visitor_id) values(p_form_id,p_visitor_id) on conflict(form_id,visitor_id) do nothing returning id into response_id;
 if response_id is null then raise exception 'You have already submitted a response from this browser'; end if;
 insert into public.audience_answers(response_id,question_id,answer)
 select response_id,(submitted.value->>'question_id')::uuid,coalesce(submitted.value->>'answer','')
 from pg_catalog.jsonb_array_elements(p_answers) as submitted(value);
 return pg_catalog.jsonb_build_object('success',true,'response_id',response_id);
end;
$function$

revoke all on function public.submit_audience_response(uuid,uuid,jsonb) from public,authenticated;
grant execute on function public.submit_audience_response(uuid,uuid,jsonb) to anon;