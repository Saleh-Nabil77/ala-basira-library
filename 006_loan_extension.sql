-- ============ Ala Basira: borrowers can ask to extend a loan; admins approve ============
alter table public.book_requests
  add column if not exists extension_requested_at timestamptz,
  add column if not exists extension_count integer not null default 0;

-- member asks for an extension on a book they currently hold
create or replace function public.request_extension(req uuid) returns text
language plpgsql security definer set search_path = public as $$
declare r public.book_requests;
begin
  select * into r from public.book_requests where id = req;
  if r.id is null or r.user_id is distinct from auth.uid() then return 'not_found'; end if;
  if r.status <> 'handed_over' then return 'not_borrowed'; end if;
  if r.extension_requested_at is not null then return 'already_requested'; end if;
  if r.extension_count >= 2 then return 'limit'; end if;
  update public.book_requests set extension_requested_at = now() where id = req;
  return 'ok';
end $$;
revoke all on function public.request_extension(uuid) from public, anon;
grant execute on function public.request_extension(uuid) to authenticated;

-- admin approves (adds days to the return date) or declines
create or replace function public.decide_extension(req uuid, approve boolean, days integer default 7) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then return 'not_admin'; end if;
  if approve then
    update public.book_requests
       set due_at = coalesce(due_at, now()) + make_interval(days => greatest(1, least(days, 60))),
           extension_count = extension_count + 1,
           extension_requested_at = null,
           reminder_sent_at = null
     where id = req;
  else
    update public.book_requests set extension_requested_at = null where id = req;
  end if;
  return 'ok';
end $$;
revoke all on function public.decide_extension(uuid, boolean, integer) from public, anon;
grant execute on function public.decide_extension(uuid, boolean, integer) to authenticated;

select 'ok' as result;
