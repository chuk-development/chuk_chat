-- Home as an HTML page (docs/HOME_HTML.md, CHAT-362).
--
-- One row per stored version of a user's Home document. The client seals the
-- document with the user's chat key (EncryptionService.encryptChatPayload,
-- envelope v "2"); the server sees only the user id, the version number and
-- the times. A model edit inserts version N+1; a tap updates the newest row
-- in place. The client keeps the newest 20 versions and deletes older rows.
create table if not exists public.home_pages (
  user_id    uuid        not null
             references auth.users (id) on delete cascade,
  version    integer     not null check (version > 0),
  ciphertext text        not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, version)
);

alter table public.home_pages enable row level security;

drop policy if exists home_pages_select_own on public.home_pages;
create policy home_pages_select_own on public.home_pages
  for select to authenticated using ((select auth.uid()) = user_id);

drop policy if exists home_pages_insert_own on public.home_pages;
create policy home_pages_insert_own on public.home_pages
  for insert to authenticated with check ((select auth.uid()) = user_id);

drop policy if exists home_pages_update_own on public.home_pages;
create policy home_pages_update_own on public.home_pages
  for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);

drop policy if exists home_pages_delete_own on public.home_pages;
create policy home_pages_delete_own on public.home_pages
  for delete to authenticated using ((select auth.uid()) = user_id);

revoke all on public.home_pages from anon;
grant select, insert, update, delete on public.home_pages to authenticated;
