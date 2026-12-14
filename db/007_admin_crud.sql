-- ============ Ala Basira: full CRUD for admins ============

-- Requests: admins can delete; admins can create a loan for a member or a walk-in borrower
drop policy if exists "admins delete requests" on public.book_requests;
create policy "admins delete requests" on public.book_requests
  for delete to authenticated using (public.is_admin());
grant delete on public.book_requests to authenticated;
grant update (status, notes, handed_over_at, due_at, name, phone, pickup, loan_period, start_date, book_id, book_title) on public.book_requests to authenticated;

create or replace function public.admin_create_request(
  p_book_id integer, p_name text, p_phone text, p_member uuid default null,
  p_status text default 'handed_over', p_due timestamptz default null, p_notes text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid; t text;
begin
  if not public.is_admin() then raise exception 'not admin'; end if;
  select title into t from public.books where id = p_book_id;
  if t is null then raise exception 'book not found'; end if;
  insert into public.book_requests (book_id, book_title, request_type, name, phone, user_id, site, status, notes)
  values (p_book_id, t, 'borrow', left(coalesce(p_name, ''), 120), left(coalesce(p_phone, ''), 40), p_member, 'admin', 'new', p_notes)
  returning id into new_id;
  if p_status <> 'new' then
    update public.book_requests set status = p_status where id = new_id;   -- fills loan dates via trigger
  end if;
  if p_due is not null then
    update public.book_requests set due_at = p_due where id = new_id;
  end if;
  return new_id;
end $$;
revoke all on function public.admin_create_request(integer, text, text, uuid, text, timestamptz, text) from public, anon;
grant execute on function public.admin_create_request(integer, text, text, uuid, text, timestamptz, text) to authenticated;

-- Messages / donations / feedback: admins can add, edit and delete
drop policy if exists "admins delete forms" on public.submissions;
create policy "admins delete forms" on public.submissions
  for delete to authenticated using (public.is_admin());
drop policy if exists "admins add forms" on public.submissions;
create policy "admins add forms" on public.submissions
  for insert to authenticated with check (public.is_admin());
grant delete on public.submissions to authenticated;
grant insert (kind, data, site, status) on public.submissions to authenticated;
grant update (status, data, kind) on public.submissions to authenticated;

-- Members: admins can edit name/phone and remove a member account
drop policy if exists "admins edit profiles" on public.profiles;
create policy "admins edit profiles" on public.profiles
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

create or replace function public.admin_delete_member(p_user uuid) returns text
language plpgsql security definer set search_path = public, auth as $$
declare em text;
begin
  if not public.is_admin() then return 'not_admin'; end if;
  if p_user = auth.uid() then return 'self'; end if;
  select lower(email) into em from auth.users where id = p_user;
  if em is null then return 'not_found'; end if;
  if exists (select 1 from public.admins where email = em) then return 'is_admin'; end if;
  delete from auth.users where id = p_user;   -- profile is removed too; their requests stay (without account link)
  return 'ok';
end $$;
revoke all on function public.admin_delete_member(uuid) from public, anon;
grant execute on function public.admin_delete_member(uuid) to authenticated;

-- Admin list: admins can see, add and remove admins (never the last one, never themselves)
drop policy if exists "admins read admins" on public.admins;
create policy "admins read admins" on public.admins for select to authenticated using (public.is_admin());
grant select on public.admins to authenticated;

create or replace function public.admin_set_admin(p_email text, p_add boolean) returns text
language plpgsql security definer set search_path = public as $$
declare e text := lower(trim(p_email));
begin
  if not public.is_admin() then return 'not_admin'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return 'bad_email'; end if;
  if p_add then
    insert into public.admins (email) values (e) on conflict do nothing;
  else
    if e = lower(coalesce(auth.jwt()->>'email', '')) then return 'self'; end if;
    if (select count(*) from public.admins) <= 1 then return 'last'; end if;
    delete from public.admins where email = e;
  end if;
  return 'ok';
end $$;
revoke all on function public.admin_set_admin(text, boolean) from public, anon;
grant execute on function public.admin_set_admin(text, boolean) to authenticated;

select 'ok' as result;
