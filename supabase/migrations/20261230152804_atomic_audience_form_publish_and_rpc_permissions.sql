-- Publish audience forms and their questions atomically under the caller's RLS permissions.
create or replace function public.create_audience_form(
  p_project_id uuid,
  p_title text,
  p_description text,
  p_questions jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  new_form_id uuid;
  new_expires_at timestamptz;
  question_item jsonb;
  question_label text;
  question_type text;
  question_options jsonb;
  question_required boolean;
  question_index integer := 0;
begin
  if p_project_id is null then
    raise exception 'A product must be selected';
  end if;
  if p_title is null or char_length(btrim(p_title)) not between 3 and 150 then
    raise exception 'Form title must be between 3 and 150 characters';
  end if;
  if char_length(coalesce(p_description, '')) > 2000 then
    raise exception 'Form description is too long';
  end if;
  if p_questions is null
     or pg_catalog.jsonb_typeof(p_questions) <> 'array'
     or pg_catalog.jsonb_array_length(p_questions) < 1
     or pg_catalog.jsonb_array_length(p_questions) > 50 then
    raise exception 'A form must contain between 1 and 50 questions';
  end if;

  insert into public.audience_forms(project_id, title, description, expires_at)
  values (p_project_id, btrim(p_title), coalesce(p_description, ''), pg_catalog.now() + interval '24 hours')
  returning id, expires_at into new_form_id, new_expires_at;

  for question_item in
    select value from pg_catalog.jsonb_array_elements(p_questions)
  loop
    question_index := question_index + 1;
    if pg_catalog.jsonb_typeof(question_item) <> 'object' then
      raise exception 'Each question must be an object';
    end if;
    question_label := btrim(coalesce(question_item->>'label', ''));
    question_type := question_item->>'answer_type';
    question_options := coalesce(question_item->'options', '[]'::jsonb);
    question_required := coalesce((question_item->>'required')::boolean, false);

    if char_length(question_label) not between 2 and 500 then
      raise exception 'Question % must have between 2 and 500 characters', question_index;
    end if;
    if question_type not in ('short_text','paragraph','single_choice','multiple_choice','dropdown','rating','yes_no') then
      raise exception 'Question % has an unsupported answer type', question_index;
    end if;
    if question_type in ('single_choice','multiple_choice','dropdown') then
      if pg_catalog.jsonb_typeof(question_options) <> 'array'
         or pg_catalog.jsonb_array_length(question_options) < 2
         or pg_catalog.jsonb_array_length(question_options) > 30 then
        raise exception 'Choice questions need between 2 and 30 options';
      end if;
      if exists (
        select 1
        from pg_catalog.jsonb_array_elements(question_options) as opt(value)
        where pg_catalog.jsonb_typeof(opt.value) <> 'string'
           or char_length(btrim(opt.value #>> '{}')) not between 1 and 150
      ) then
        raise exception 'Each choice must be text between 1 and 150 characters';
      end if;
    else
      question_options := '[]'::jsonb;
    end if;

    insert into public.audience_questions(form_id, label, answer_type, options, required, sort_order)
    values (new_form_id, question_label, question_type, question_options, question_required, question_index - 1);
  end loop;

  return pg_catalog.jsonb_build_object('id', new_form_id, 'expires_at', new_expires_at);
end;
$function$;

revoke all on function public.create_audience_form(uuid, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.create_audience_form(uuid, text, text, jsonb) to authenticated;

-- These endpoints intentionally support public form display/submission.
-- They are callable by anonymous respondents, not by every signed-in account.
alter function public.get_audience_form(uuid) set search_path = '';
alter function public.get_public_product_name(uuid) set search_path = '';
alter function public.has_audience_response(uuid, uuid) set search_path = '';
alter function public.submit_audience_response(uuid, uuid, jsonb) set search_path = '';

revoke execute on function public.get_audience_form(uuid) from public, authenticated;
revoke execute on function public.get_public_product_name(uuid) from public, authenticated;
revoke execute on function public.has_audience_response(uuid, uuid) from public, authenticated;
revoke execute on function public.submit_audience_response(uuid, uuid, jsonb) from public, authenticated;

grant execute on function public.get_audience_form(uuid) to anon;
grant execute on function public.get_public_product_name(uuid) to anon;
grant execute on function public.has_audience_response(uuid, uuid) to anon;
grant execute on function public.submit_audience_response(uuid, uuid, jsonb) to anon;

-- Trigger functions are not RPC endpoints; remove direct Data API execution grants.
revoke all on function public.prevent_invitation_tampering() from public, anon, authenticated;
revoke all on function public.prevent_member_tampering() from public, anon, authenticated;
revoke all on function public.prevent_project_owner_change() from public, anon, authenticated;
revoke all on function public.set_updated_at() from public, anon, authenticated;
