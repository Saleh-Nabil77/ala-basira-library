-- ============ Ala Basira: accounts + admin panel ============

-- 1) Member profiles (filled automatically when someone registers)
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  full_name  text check (char_length(full_name) <= 120),
  phone      text check (char_length(phone) <= 40),
  email      text,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, phone, email)
  values (new.id,
          left(coalesce(new.raw_user_meta_data->>'full_name', ''), 120),
          left(coalesce(new.raw_user_meta_data->>'phone', ''), 40),
          lower(new.email))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 2) Admin list (the 6 team emails)
create table if not exists public.admins (email text primary key);
alter table public.admins enable row level security;
insert into public.admins (email) values
  ('salehalyazidy037@gmail.com'),
  ('bajoryy@gmail.com'),
  ('osama.s.m71@gmail.com'),
  ('amromar23121947@gmail.com'),
  ('knanfady319@gmail.com'),
  ('basilleno@gmail.com')
on conflict do nothing;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins
                 where email = lower(coalesce(auth.jwt()->>'email', '')));
$$;
revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to anon, authenticated;

-- 3) Borrow requests now belong to a logged-in member
alter table public.book_requests
  add column if not exists user_id uuid default auth.uid() references auth.users(id) on delete set null;

drop policy if exists "anyone can send a request" on public.book_requests;
drop policy if exists "members can send a request" on public.book_requests;
create policy "members can send a request" on public.book_requests
  for insert to authenticated
  with check (status = 'new' and notes is null and user_id = auth.uid());
revoke insert on public.book_requests from anon;

drop policy if exists "members see own requests" on public.book_requests;
create policy "members see own requests" on public.book_requests
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

drop policy if exists "members see own profile" on public.profiles;
create policy "members see own profile" on public.profiles
  for select to authenticated using (id = auth.uid() or public.is_admin());
drop policy if exists "members edit own profile" on public.profiles;
create policy "members edit own profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

grant select on public.book_requests to authenticated;
grant select on public.profiles to authenticated;
grant update (full_name, phone) on public.profiles to authenticated;

-- 4) Admin powers (only for emails in public.admins)
drop policy if exists "admins update requests" on public.book_requests;
create policy "admins update requests" on public.book_requests
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
grant update (status, notes) on public.book_requests to authenticated;

drop policy if exists "admins read forms" on public.submissions;
create policy "admins read forms" on public.submissions
  for select to authenticated using (public.is_admin());
drop policy if exists "admins update forms" on public.submissions;
create policy "admins update forms" on public.submissions
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.submissions to authenticated;
grant update (status) on public.submissions to authenticated;

drop policy if exists "admins edit books" on public.books;
create policy "admins edit books" on public.books
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admins add books" on public.books;
create policy "admins add books" on public.books
  for insert to authenticated with check (public.is_admin());
grant update (title, author, category, pages, status, copies, short_summary, full_summary, img, loan_weeks, sort, updated_at)
  on public.books to authenticated;
grant insert on public.books to authenticated;

select 'ok' as result, (select count(*) from public.admins) as admins;
