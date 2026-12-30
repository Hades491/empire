-- Validate every public audience response server-side before writing it.
create or replace function public.submit_audience_response(
  p_form_id uuid,
  p_visitor_id uuid,
  p_answers jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  form_row public.audience_forms%rowtype;
  response_id uuid;
  question_row record;
  answer_row jsonb;
  answer_text text;
  parsed_answer jsonb;
  question_total integer;
begin
  if p_form_id is null or p_visitor_id is null or p_answers is null
     or pg_catalog.jsonb_typeof(p_answers) <> 'array' then
    raise exception 'Invalid response payload';
  end if;
  if pg_catalog.jsonb_array_length(p_answers) > 50
     or pg_catalog.octet_length(p_answers::text) > 300000 then
    raise exception 'Response payload is too large';
  end if;

  select * into form_row from public.audience_forms where id = p_form_id;
  if not found then raise exception 'Form not found'; end if;
  if not form_row.is_active or form_row.expires_at <= pg_catalog.now() then
    raise exception 'This form is closed or its 24-hour collection window has expired';
  end if;

  select pg_catalog.count(*)::integer into question_total
  from public.audience_questions where form_id = p_form_id;
  if question_total < 1 or question_total > 50
     or pg_catalog.jsonb_array_length(p_answers) <> question_total then
    raise exception 'The response does not match this form';
  end if;

  if exists (
    select 1 from pg_catalog.jsonb_array_elements(p_answers) as submitted(value)
    where pg_catalog.jsonb_typeof(submitted.value) <> 'object'
       or coalesce(submitted.value->>'question_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  ) then
    raise exception 'Invalid answer format';
  end if;

  if exists (
    select submitted.value->>'question_id'
    from pg_catalog.jsonb_array_elements(p_answers) as submitted(value)
    group by submitted.value->>'question_id'
    having pg_catalog.count(*) > 1
  ) then
    raise exception 'Duplicate question answers are not allowed';
  end if;

  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(p_answers) as submitted(value)
    left join public.audience_questions as question_check
      on question_check.id = (submitted.value->>'question_id')::uuid
    where question_check.id is null or question_check.form_id <> p_form_id
  ) then
    raise exception 'Invalid question reference';
  end if;

  for question_row in
    select aq.* from public.audience_questions as aq
    where aq.form_id = p_form_id order by aq.sort_order
  loop
    answer_row := null;
    select submitted.value into answer_row
    from pg_catalog.jsonb_array_elements(p_answers) as submitted(value)
    where submitted.value->>'question_id' = question_row.id::text limit 1;
    answer_text := coalesce(answer_row->>'answer', '');

    if question_row.required and pg_catalog.length(pg_catalog.btrim(answer_text)) = 0 then
      raise exception 'Please answer required question: %', question_row.label;
    end if;
    if question_row.answer_type = 'short_text' and pg_catalog.length(answer_text) > 1000 then
      raise exception 'Short answers must be 1000 characters or fewer';
    end if;
    if question_row.answer_type = 'paragraph' and pg_catalog.length(answer_text) > 5000 then
      raise exception 'Paragraph answers must be 5000 characters or fewer';
    end if;
    if question_row.answer_type in ('single_choice','dropdown')
       and answer_text <> '' and not (question_row.options ? answer_text) then
      raise exception 'Invalid option selected';
    end if;
    if question_row.answer_type = 'yes_no' and answer_text <> ''
       and answer_text not in ('Yes','No') then
      raise exception 'Invalid option selected';
    end if;
    if question_row.answer_type = 'rating' and answer_text <> ''
       and answer_text !~ '^[1-5]$' then
      raise exception 'Rating must be between 1 and 5';
    end if;

    if question_row.answer_type = 'multiple_choice' then
      if answer_text = '' then parsed_answer := '[]'::jsonb;
      else
        begin
          parsed_answer := answer_text::jsonb;
        exception when others then
          raise exception 'Invalid multiple choice answer';
        end;
      end if;
      if pg_catalog.jsonb_typeof(parsed_answer) <> 'array'
         or pg_catalog.jsonb_array_length(parsed_answer) > 30 then
        raise exception 'Invalid multiple choice answer';
      end if;
      if question_row.required and pg_catalog.jsonb_array_length(parsed_answer) = 0 then
        raise exception 'Please answer required question: %', question_row.label;
      end if;
      if exists (
        select 1
        from pg_catalog.jsonb_array_elements(parsed_answer) as selected(value)
        where pg_catalog.jsonb_typeof(selected.value) <> 'string'
           or not (question_row.options ? (selected.value #>> '{}'))
      ) then
        raise exception 'Invalid option selected';
      end if;
    end if;
  end loop;

  insert into public.audience_responses(form_id, visitor_id)
  values (p_form_id, p_visitor_id)
  on conflict (form_id, visitor_id) do nothing
  returning id into response_id;
  if response_id is null then
    raise exception 'You have already submitted a response from this browser';
  end if;

  insert into public.audience_answers(response_id, question_id, answer)
  select response_id, (submitted.value->>'question_id')::uuid,
         coalesce(submitted.value->>'answer', '')
  from pg_catalog.jsonb_array_elements(p_answers) as submitted(value);

  return pg_catalog.jsonb_build_object('success', true, 'response_id', response_id);
end;
$function$;

alter function public.submit_audience_response(uuid, uuid, jsonb) set search_path = '';
revoke execute on function public.submit_audience_response(uuid, uuid, jsonb) from public, authenticated;
grant execute on function public.submit_audience_response(uuid, uuid, jsonb) to anon;
