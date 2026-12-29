-- EMPIRE private project workspaces and owner-controlled collaboration
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

create table if not exists public.project_members (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('editor','viewer')),
  joined_at timestamptz not null default now(),
  member_email text not null default '',
  unique (project_id, user_id)
);

create table if not exists public.project_invitations (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  invite_email text not null check (char_length(invite_email) between 3 and 320),
  role text not null check (role in ('editor','viewer')),
  token uuid not null unique default gen_random_uuid(),
  invited_by uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists project_members_user_project_idx on public.project_members(user_id, project_id);
create index if not exists project_invitations_project_idx on public.project_invitations(project_id);

create or replace function private.current_project_role(p_project_id uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select case
    when (select auth.uid()) is null then null
    when exists (select 1 from public.projects p where p.id = p_project_id and p.user_id = (select auth.uid())) then 'owner'
    else (select pm.role from public.project_members pm where pm.project_id = p_project_id and pm.user_id = (select auth.uid()) limit 1)
  end;
$$;

alter table public.project_members enable row level security;
alter table public.project_invitations enable row level security;
revoke all on table public.project_members, public.project_invitations from anon, authenticated;
grant select on table public.project_members to authenticated;
grant select (id, project_id, invite_email, role, invited_by, expires_at, accepted_at, created_at)
on table public.project_invitations to authenticated;

drop policy if exists "Users can view their own projects" on public.projects;
drop policy if exists "Users can update their own projects" on public.projects;
drop policy if exists "Users can delete their own projects" on public.projects;
drop policy if exists "Users can create their own projects" on public.projects;

create policy "Project members can view projects" on public.projects for select to authenticated
using ((select private.current_project_role(id)) is not null);
create policy "Owners and editors can update projects" on public.projects for update to authenticated
using ((select private.current_project_role(id)) in ('owner','editor'))
with check ((select private.current_project_role(id)) in ('owner','editor'));
create policy "Owners can delete projects" on public.projects for delete to authenticated
using ((select private.current_project_role(id)) = 'owner');
create policy "Users can create their own projects" on public.projects for insert to authenticated
with check ((select auth.uid()) = user_id);

create policy "Project members can view membership" on public.project_members for select to authenticated
using ((select private.current_project_role(project_id)) is not null);
create policy "Owners can view project invitations" on public.project_invitations for select to authenticated
using ((select private.current_project_role(project_id)) = 'owner');

create or replace function public.prevent_project_owner_change()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.user_id is distinct from old.user_id then
    raise exception 'Project ownership cannot be changed directly';
  end if;
  return new;
end;
$$;
drop trigger if exists prevent_project_owner_change on public.projects;
create trigger prevent_project_owner_change before update of user_id on public.projects
for each row execute function public.prevent_project_owner_change();

create or replace function public.create_project_invitation(p_project_id uuid, p_email text, p_role text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_token uuid; v_email text := lower(trim(p_email));
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the project owner can invite members'; end if;
  if p_role not in ('editor','viewer') then raise exception 'Invalid role'; end if;
  if v_email is null or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Enter a valid email address'; end if;
  if exists (select 1 from auth.users u where u.id = auth.uid() and lower(u.email) = v_email) then raise exception 'The owner already has access'; end if;
  insert into public.project_invitations(project_id, invite_email, role, invited_by)
  values (p_project_id, v_email, p_role, auth.uid()) returning token into v_token;
  return v_token;
end;
$$;

create or replace function public.accept_project_invitation(p_token uuid)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_inv public.project_invitations%rowtype; v_email text;
begin
  if auth.uid() is null then raise exception 'Sign in before accepting an invitation'; end if;
  v_email := lower(coalesce(auth.jwt() ->> 'email',''));
  if v_email = '' then raise exception 'Your account has no email address'; end if;
  select * into v_inv from public.project_invitations
  where token = p_token and accepted_at is null and expires_at > now() for update;
  if not found then raise exception 'Invitation is invalid, expired, or already used'; end if;
  if v_inv.invite_email <> v_email then raise exception 'Sign in with the email address the owner invited'; end if;
  if exists (select 1 from public.projects p where p.id = v_inv.project_id and p.user_id = auth.uid()) then raise exception 'You already own this project'; end if;
  insert into public.project_members(project_id,user_id,role,member_email)
  values (v_inv.project_id,auth.uid(),v_inv.role,v_email)
  on conflict (project_id,user_id) do update set role = excluded.role, member_email = excluded.member_email;
  update public.project_invitations set accepted_at = now() where id = v_inv.id;
  return v_inv.project_id;
end;
$$;

create or replace function public.remove_project_member(p_project_id uuid, p_user_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the owner can remove members'; end if;
  delete from public.project_members where project_id = p_project_id and user_id = p_user_id;
end;
$$;

create or replace function public.set_project_member_role(p_project_id uuid, p_user_id uuid, p_role text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the owner can change member permissions'; end if;
  if p_role not in ('editor','viewer') then raise exception 'Invalid role'; end if;
  update public.project_members set role = p_role where project_id = p_project_id and user_id = p_user_id;
  if not found then raise exception 'Project member not found'; end if;
end;
$$;

create or replace function public.revoke_project_invitation(p_invitation_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_project_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select project_id into v_project_id from public.project_invitations where id = p_invitation_id;
  if v_project_id is null or private.current_project_role(v_project_id) <> 'owner' then raise exception 'Only the owner can revoke this invitation'; end if;
  delete from public.project_invitations where id = p_invitation_id;
end;
$$;

revoke all on function private.current_project_role(uuid) from public, anon;
grant execute on function private.current_project_role(uuid) to authenticated;
revoke all on function public.prevent_project_owner_change() from public, anon, authenticated;
revoke all on function public.create_project_invitation(uuid,text,text) from public, anon;
revoke all on function public.accept_project_invitation(uuid) from public, anon;
revoke all on function public.remove_project_member(uuid,uuid) from public, anon;
revoke all on function public.set_project_member_role(uuid,uuid,text) from public, anon;
revoke all on function public.revoke_project_invitation(uuid) from public, anon;
grant execute on function public.create_project_invitation(uuid,text,text) to authenticated;
grant execute on function public.accept_project_invitation(uuid) to authenticated;
grant execute on function public.remove_project_member(uuid,uuid) to authenticated;
grant execute on function public.set_project_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.revoke_project_invitation(uuid) to authenticated;

revoke all on table public.projects from anon;
grant select, insert, update, delete on table public.projects to authenticated;
