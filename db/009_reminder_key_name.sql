-- Ala Basira: accept the Brevo key saved under the name 'basirah'
create or replace function public.send_due_reminders() returns integer
language plpgsql security definer set search_path = public, extensions as $$
declare
  api_key text; sender text; r record; n int := 0; html text;
begin
  select decrypted_secret into api_key from vault.decrypted_secrets where name in ('brevo_api_key', 'basirah') order by (name = 'brevo_api_key') desc limit 1;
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

create or replace function public.reminders_ready() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() and exists (select 1 from vault.decrypted_secrets where name in ('brevo_api_key', 'basirah') and decrypted_secret like 'xkeysib-%')
                           and exists (select 1 from vault.decrypted_secrets where name = 'brevo_sender_email');
$$;
revoke all on function public.reminders_ready() from public;
grant execute on function public.reminders_ready() to authenticated;

select (select count(*) from vault.secrets where name = 'basirah') as key_saved,
       (select bool_and(decrypted_secret like 'xkeysib-%') from vault.decrypted_secrets where name = 'basirah') as key_type_ok,
       (select count(*) from vault.secrets where name = 'brevo_sender_email') as sender_saved;
