-- ============ Ala Basira: loan dates, auto book status, return reminders ============

-- 1) Loan dates on each request
alter table public.book_requests
  add column if not exists handed_over_at   timestamptz,
  add column if not exists due_at           timestamptz,
  add column if not exists returned_at      timestamptz,
  add column if not exists reminder_sent_at timestamptz;
grant update (handed_over_at, due_at) on public.book_requests to authenticated;

-- 2) When an admin marks "with the borrower", fill the dates automatically
create or replace function public.request_status_dates() returns trigger
language plpgsql security definer set search_path = public as $$
declare wk int;
begin
  if new.status = 'handed_over' and old.status is distinct from 'handed_over' then
    new.handed_over_at := coalesce(new.handed_over_at, now());
    if new.due_at is null then
      select coalesce(loan_weeks, 2) into wk from public.books where id = new.book_id;
      new.due_at := new.handed_over_at + make_interval(weeks => coalesce(wk, 2));
    end if;
    new.returned_at := null;
    new.reminder_sent_at := null;
  elsif new.status = 'returned' and old.status is distinct from 'returned' then
    new.returned_at := now();
  end if;
  if new.due_at is distinct from old.due_at and new.status = 'handed_over' then
    new.reminder_sent_at := null;  -- due date changed: allow a new reminder
  end if;
  return new;
end $$;
drop trigger if exists request_status_dates on public.book_requests;
create trigger request_status_dates before update on public.book_requests
  for each row execute function public.request_status_dates();

-- 3) Keep the book's available/borrowed status in step with the loans
create or replace function public.sync_book_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare out_count int; total int;
begin
  if new.book_id is null then return new; end if;
  select count(*) into out_count from public.book_requests
   where book_id = new.book_id and status = 'handed_over';
  select copies into total from public.books where id = new.book_id;
  update public.books
     set status = case when out_count >= greatest(coalesce(total, 1), 1) then 'borrowed' else 'available' end,
         updated_at = now()
   where id = new.book_id;
  return new;
end $$;
drop trigger if exists sync_book_status on public.book_requests;
create trigger sync_book_status after update of status on public.book_requests
  for each row execute function public.sync_book_status();

-- 4) Email reminder 24 hours before the return date (runs every hour)
create extension if not exists pg_net;
create extension if not exists pg_cron;

create or replace function public.send_due_reminders() returns integer
language plpgsql security definer set search_path = public, extensions as $$
declare
  api_key text; sender text; r record; n int := 0; html text;
begin
  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'brevo_api_key';
  select decrypted_secret into sender  from vault.decrypted_secrets where name = 'brevo_sender_email';
  if api_key is null or sender is null then return 0; end if;   -- email not set up yet

  for r in
    select q.id, q.book_title, q.due_at, coalesce(nullif(p.full_name, ''), q.name, '') as nm, u.email
      from public.book_requests q
      join auth.users u on u.id = q.user_id
      left join public.profiles p on p.id = q.user_id
     where q.status = 'handed_over'
       and q.reminder_sent_at is null
       and q.due_at is not null
       and q.due_at > now()
       and q.due_at <= now() + interval '24 hours'
  loop
    html := '<div dir="rtl" style="font-family:Arial,sans-serif;font-size:16px;line-height:1.8">'
         || '<p>السلام عليكم ' || coalesce(r.nm, '') || '،</p>'
         || '<p>نذكّرك بأن موعد إرجاع كتاب <b>«' || r.book_title || '»</b> هو <b>'
         || to_char(r.due_at at time zone 'Asia/Kuala_Lumpur', 'YYYY-MM-DD') || '</b>.</p>'
         || '<p>يمكنك إرجاعه في الحلقة القادمة. وإن احتجت تمديد المدة فراسلنا على واتساب: '
         || '<a href="https://wa.me/601111885931">+60 11-1188 5931</a></p>'
         || '<p>جزاك الله خيراً،<br>مكتبة «على بصيرة» الوقفية</p></div>';
    perform net.http_post(
      url     := 'https://api.brevo.com/v3/smtp/email',
      headers := jsonb_build_object('api-key', api_key, 'Content-Type', 'application/json', 'accept', 'application/json'),
      body    := jsonb_build_object(
                   'sender', jsonb_build_object('name', 'مكتبة على بصيرة', 'email', sender),
                   'to', jsonb_build_array(jsonb_build_object('email', r.email, 'name', r.nm)),
                   'subject', 'تذكير: موعد إرجاع كتاب «' || r.book_title || '» غداً',
                   'htmlContent', html)
    );
    update public.book_requests set reminder_sent_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.send_due_reminders() from public, anon, authenticated;

do $$ begin
  perform cron.unschedule('ala-basira-due-reminders');
exception when others then null; end $$;
select cron.schedule('ala-basira-due-reminders', '5 * * * *', 'select public.send_due_reminders()');

-- tells the admin panel whether email reminders are switched on
create or replace function public.reminders_ready() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() and exists (select 1 from vault.decrypted_secrets where name = 'brevo_api_key')
                           and exists (select 1 from vault.decrypted_secrets where name = 'brevo_sender_email');
$$;
revoke all on function public.reminders_ready() from public;
grant execute on function public.reminders_ready() to authenticated;

select 'ok' as result;
