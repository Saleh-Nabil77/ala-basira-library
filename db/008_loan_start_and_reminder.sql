-- ============ Ala Basira: loan starts at the nearest circle day (Tue/Fri) + reminder text with extension steps ============

-- nearest Tuesday or Friday on/after a given moment (Kuala Lumpur time)
create or replace function public.next_circle_day(ts timestamptz) returns date
language sql immutable set search_path = public as $$
  select d::date from generate_series((ts at time zone 'Asia/Kuala_Lumpur')::date,
                                      (ts at time zone 'Asia/Kuala_Lumpur')::date + 6, interval '1 day') d
   where extract(dow from d) in (2, 5) order by d limit 1;
$$;

create or replace function public.request_status_dates() returns trigger
language plpgsql security definer set search_path = public as $$
declare wk int; start_day date;
begin
  if new.status = 'handed_over' and old.status is distinct from 'handed_over' then
    new.handed_over_at := coalesce(new.handed_over_at, now());
    if new.due_at is null then
      select coalesce(loan_weeks, 2) into wk from public.books where id = new.book_id;
      start_day := public.next_circle_day(coalesce(new.created_at, now()));
      new.due_at := ((start_day + make_interval(weeks => coalesce(wk, 2)))::timestamp + time '22:00') at time zone 'Asia/Kuala_Lumpur';
    end if;
    new.returned_at := null;
    new.reminder_sent_at := null;
  elsif new.status = 'returned' and old.status is distinct from 'returned' then
    new.returned_at := now();
  end if;
  if new.due_at is distinct from old.due_at and new.status = 'handed_over' then
    new.reminder_sent_at := null;
  end if;
  return new;
end $$;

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
       and q.due_at <= now() + interval '48 hours'
  loop
    html := '<div dir="rtl" style="font-family:Arial,sans-serif;font-size:16px;line-height:1.8">'
         || '<p>السلام عليكم ' || coalesce(r.nm, '') || '،</p>'
         || '<p>نذكّرك بأن موعد إرجاع كتاب <b>«' || r.book_title || '»</b> هو <b>'
         || to_char(r.due_at at time zone 'Asia/Kuala_Lumpur', 'YYYY-MM-DD') || '</b>.</p>'
         || '<p>يمكنك إرجاعه في الحلقة القادمة (الثلاثاء أو الجمعة).</p>'
         || '<p style="background:#f3efe2;border-radius:10px;padding:10px 14px">إذا أحببت أن تزيد مدة الاستعارة: ادخل على الموقع '
         || '<a href="https://ala-basira.pages.dev">ala-basira.pages.dev</a>، ثم اضغط على <b>حسابي</b>، ثم <b>تمديد فترة الإستعارة</b>.</p>'
         || '<p>للاستفسار راسلنا على واتساب: <a href="https://wa.me/601111885931">+60 11-1188 5931</a></p>'
         || '<p>جزاك الله خيراً،<br>مكتبة «على بصيرة» الوقفية</p></div>';
    perform net.http_post(
      url     := 'https://api.brevo.com/v3/smtp/email',
      headers := jsonb_build_object('api-key', api_key, 'Content-Type', 'application/json', 'accept', 'application/json'),
      body    := jsonb_build_object(
                   'sender', jsonb_build_object('name', 'مكتبة على بصيرة', 'email', sender),
                   'to', jsonb_build_array(jsonb_build_object('email', r.email, 'name', r.nm)),
                   'subject', 'تذكير: اقترب موعد إرجاع كتاب «' || r.book_title || '»',
                   'htmlContent', html)
    );
    update public.book_requests set reminder_sent_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.send_due_reminders() from public, anon, authenticated;

select public.next_circle_day(now()) as next_circle_day_from_today;
