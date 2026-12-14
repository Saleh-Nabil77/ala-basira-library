-- ============ Ala Basira: admins can add / edit / delete books and upload covers ============

-- covers bucket (public to read, only admins can write)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('covers', 'covers', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 2097152,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists "admins upload covers" on storage.objects;
create policy "admins upload covers" on storage.objects
  for insert to authenticated with check (bucket_id = 'covers' and public.is_admin());
drop policy if exists "admins update covers" on storage.objects;
create policy "admins update covers" on storage.objects
  for update to authenticated using (bucket_id = 'covers' and public.is_admin())
  with check (bucket_id = 'covers' and public.is_admin());
drop policy if exists "admins delete covers" on storage.objects;
create policy "admins delete covers" on storage.objects
  for delete to authenticated using (bucket_id = 'covers' and public.is_admin());

-- admins can delete books (requests keep the book title)
drop policy if exists "admins delete books" on public.books;
create policy "admins delete books" on public.books
  for delete to authenticated using (public.is_admin());
grant delete on public.books to authenticated;
grant insert on public.books to authenticated;
grant update (title, author, category, pages, status, copies, short_summary, full_summary, img, loan_weeks, sort, updated_at)
  on public.books to authenticated;

select 'ok' as result;
