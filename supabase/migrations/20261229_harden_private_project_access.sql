-- Harden EMPIRE project collaboration: invoker RPCs, invitation acceptance and least-privilege grants.
alter table public.project_invitations add column if not exists accepted_by uuid references auth.users(id) on delete set null;
alter table public.project_members add column if not exists invitation_id uuid unique references public.project_invitations(id) on delete set null;

drop policy if exists "Project members can view membership" on public.project_members;
drop policy if exists "Invited users can accept membership" on public.project_members;
drop policy if exists "Owners can update project members" on public.project_members;
drop policy if exists "Owners can remove project members" on public.project_members;
drop policy if exists "Owners can view project invitations" on public.project_invitations;
drop policy if exists "Owners and invitees can view invitations" on public.project_invitations;
drop policy if exists "Owners can create invitations" on public.project_invitations;
drop policy if exists "Invitees can accept their invitations" on public.project_invitations;
drop policy if exists "Owners can revoke invitations" on public.project_invitations;

create policy "Project members can view membership" on public.project_members for select to authenticated
using ((select private.current_project_role(project_id)) is not null);
create policy "Invited users can accept membership" on public.project_members for insert to authenticated
with check (
  project_members.user_id = (select auth.uid())
  and project_members.member_email = lower(coalesce(auth.jwt() ->> 'email',''))
  and project_members.invitation_id is not null
  and exists (
    select 1 from public.project_invitations i
    where i.id = project_members.invitation_id
      and i.project_id = project_members.project_id
      and i.accepted_by = (select auth.uid())
      and i.accepted_at is not null
      and i.invite_email = lower(coalesce(auth.jwt() ->> 'email',''))
      and i.role = project_members.role
  )
);
create policy "Owners can update project members" on public.project_members for update to authenticated
using ((select private.current_project_role(project_id)) = 'owner')
with check ((select private.current_project_role(project_id)) = 'owner');
create policy "Owners can remove project members" on public.project_members for delete to authenticated
using ((select private.current_project_role(project_id)) = 'owner');

create policy "Owners and invitees can view invitations" on public.project_invitations for select to authenticated
using ((select private.current_project_role(project_id)) = 'owner' or invite_email = lower(coalesce(auth.jwt() ->> 'email','')));
create policy "Owners can create invitations" on public.project_invitations for insert to authenticated
with check ((select private.current_project_role(project_id)) = 'owner' and invited_by = (select auth.uid()) and role in ('editor','viewer') and accepted_at is null and accepted_by is null);
create policy "Invitees can accept their invitations" on public.project_invitations for update to authenticated
using (invite_email = lower(coalesce(auth.jwt() ->> 'email','')) and accepted_at is null and expires_at > now())
with check (invite_email = lower(coalesce(auth.jwt() ->> 'email','')) and accepted_at is not null and accepted_by = (select auth.uid()));
create policy "Owners can revoke invitations" on public.project_invitations for delete to authenticated
using ((select private.current_project_role(project_id)) = 'owner');

create or replace function public.prevent_invitation_tampering()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.id is distinct from old.id
    or new.project_id is distinct from old.project_id
    or new.invite_email is distinct from old.invite_email
    or new.role is distinct from old.role
    or new.token is distinct from old.token
    or new.invited_by is distinct from old.invited_by
    or new.expires_at is distinct from old.expires_at
    or new.created_at is distinct from old.created_at
    or old.accepted_at is not null
    or new.accepted_at is null
    or new.accepted_by is distinct from auth.uid()
  then raise exception 'Invitation fields cannot be changed'; end if;
  return new;
end;
$$;
drop trigger if exists prevent_invitation_tampering on public.project_invitations;
create trigger prevent_invitation_tampering before update on public.project_invitations
for each row execute function public.prevent_invitation_tampering();

create or replace function public.prevent_member_tampering()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.id is distinct from old.id
    or new.project_id is distinct from old.project_id
    or new.user_id is distinct from old.user_id
    or new.invitation_id is distinct from old.invitation_id
    or new.member_email is distinct from old.member_email
    or new.joined_at is distinct from old.joined_at
  then raise exception 'Only the member role can be changed'; end if;
  return new;
end;
$$;
drop trigger if exists prevent_member_tampering on public.project_members;
create trigger prevent_member_tampering before update on public.project_members
for each row execute function public.prevent_member_tampering();

create or replace function public.create_project_invitation(p_project_id uuid, p_email text, p_role text)
returns uuid language plpgsql set search_path = ''
as $$
declare v_token uuid; v_email text := lower(trim(p_email));
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the project owner can invite members'; end if;
  if p_role not in ('editor','viewer') then raise exception 'Invalid role'; end if;
  if v_email is null or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\\.[^[:space:]@]+$' then raise exception 'Enter a valid email address'; end if;
  if exists (select 1 from auth.users u where u.id = auth.uid() and lower(u.email) = v_email) then raise exception 'The owner already has access'; end if;
  if exists (select 1 from public.project_members pm where pm.project_id = p_project_id and pm.member_email = v_email) then raise exception 'This person is already a project member'; end if;
  insert into public.project_invitations(project_id, invite_email, role, invited_by) values (p_project_id, v_email, p_role, auth.uid()) returning token into v_token;
  return v_token;
end;
$$;

create or replace function public.accept_project_invitation(p_token uuid)
returns uuid language plpgsql set search_path = ''
as $$
declare v_inv public.project_invitations%rowtype; v_email text;
begin
  if auth.uid() is null then raise exception 'Sign in before accepting an invitation'; end if;
  v_email := lower(coalesce(auth.jwt() ->> 'email',''));
  select * into v_inv from public.project_invitations
  where token = p_token and accepted_at is null and expires_at > now() and invite_email = v_email for update;
  if not found then raise exception 'Invitation is invalid, expired, or belongs to another email address'; end if;
  if exists (select 1 from public.projects p where p.id = v_inv.project_id and p.user_id = auth.uid()) then raise exception 'You already own this project'; end if;
  if exists (select 1 from public.project_members pm where pm.project_id = v_inv.project_id and pm.user_id = auth.uid()) then raise exception 'You are already a project member'; end if;
  update public.project_invitations set accepted_at = now(), accepted_by = auth.uid() where id = v_inv.id;
  insert into public.project_members(project_id,user_id,role,member_email,invitation_id) values (v_inv.project_id,auth.uid(),v_inv.role,v_email,v_inv.id);
  return v_inv.project_id;
end;
$$;

create or replace function public.remove_project_member(p_project_id uuid, p_user_id uuid)
returns void language plpgsql set search_path = ''
as $$
begin
  if auth.uid() is null or private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the owner can remove members'; end if;
  delete from public.project_members where project_id = p_project_id and user_id = p_user_id;
end;
$$;

create or replace function public.set_project_member_role(p_project_id uuid, p_user_id uuid, p_role text)
returns void language plpgsql set search_path = ''
as $$
begin
  if auth.uid() is null or private.current_project_role(p_project_id) <> 'owner' then raise exception 'Only the owner can change member permissions'; end if;
  if p_role not in ('editor','viewer') then raise exception 'Invalid role'; end if;
  update public.project_members set role = p_role where project_id = p_project_id and user_id = p_user_id;
  if not found then raise exception 'Project member not found'; end if;
end;
$$;

create or replace function public.revoke_project_invitation(p_invitation_id uuid)
returns void language plpgsql set search_path = ''
as $$
declare v_project_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select project_id into v_project_id from public.project_invitations where id = p_invitation_id;
  if v_project_id is null or private.current_project_role(v_project_id) <> 'owner' then raise exception 'Only the owner can revoke this invitation'; end if;
  delete from public.project_invitations where id = p_invitation_id;
end;
$$;

revoke all on function public.create_project_invitation(uuid,text,text) from public, anon;
revoke all on function public.accept_project_invitation(uuid) from public, anon;
revoke all on function public.remove_project_member(uuid,uuid) from public, anon;
revoke all on function public.set_project_member_role(uuid,uuid,text) from public, anon;
revoke all on function public.revoke_project_invitation(uuid) from public, anon;
revoke all on function public.prevent_invitation_tampering() from public, anon, authenticated;
revoke all on function public.prevent_member_tampering() from public, anon, authenticated;
grant execute on function public.create_project_invitation(uuid,text,text) to authenticated;
grant execute on function public.accept_project_invitation(uuid) to authenticated;
grant execute on function public.remove_project_member(uuid,uuid) to authenticated;
grant execute on function public.set_project_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.revoke_project_invitation(uuid) to authenticated;

revoke all on table public.projects from anon, authenticated;
grant select, insert, update, delete on table public.projects to authenticated;
revoke all on table public.project_members from anon, authenticated;
grant select, insert, update, delete on table public.project_members to authenticated;
revoke all on table public.project_invitations from anon, authenticated;
grant select, insert, update, delete on table public.project_invitations to authenticated;
