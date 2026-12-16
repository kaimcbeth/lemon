-- Lemon Party: accounts, friends and shared files.
-- Everything is prefixed lemon_ so it can live beside other apps in one project.

create table if not exists public.lemon_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null check (username ~ '^[A-Za-z0-9._-]{3,20}$'),
  created_at timestamptz not null default now()
);
create unique index if not exists lemon_profiles_username_key on public.lemon_profiles (lower(username));

create table if not exists public.lemon_friendships (
  requester uuid not null references public.lemon_profiles(id) on delete cascade,
  addressee uuid not null references public.lemon_profiles(id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (requester, addressee),
  check (requester <> addressee)
);
create index if not exists lemon_friendships_addressee_idx on public.lemon_friendships (addressee);

create table if not exists public.lemon_party_files (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references public.lemon_profiles(id) on delete cascade,
  recipient uuid not null references public.lemon_profiles(id) on delete cascade,
  name text not null check (length(name) between 1 and 255),
  size bigint not null check (size >= 0),
  path text not null,
  message text not null default '' check (length(message) <= 500),
  created_at timestamptz not null default now(),
  saved_at timestamptz
);
create index if not exists lemon_party_files_recipient_idx on public.lemon_party_files (recipient, created_at desc);
create index if not exists lemon_party_files_sender_idx on public.lemon_party_files (sender, created_at desc);
create index if not exists lemon_party_files_path_idx on public.lemon_party_files (path);

alter table public.lemon_profiles enable row level security;
alter table public.lemon_friendships enable row level security;
alter table public.lemon_party_files enable row level security;

-- Are a and b friends (both said yes)?
create or replace function public.lemon_are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.lemon_friendships f
    where f.accepted and ((f.requester = a and f.addressee = b) or (f.requester = b and f.addressee = a))
  );
$$;

-- Profiles: anyone signed in can look up usernames; you can only make or change your own.
drop policy if exists "read profiles" on public.lemon_profiles;
create policy "read profiles" on public.lemon_profiles for select to authenticated using (true);
drop policy if exists "make own profile" on public.lemon_profiles;
create policy "make own profile" on public.lemon_profiles for insert to authenticated with check (id = (select auth.uid()));
drop policy if exists "change own profile" on public.lemon_profiles;
create policy "change own profile" on public.lemon_profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Friendships: you see your own; changes go through the functions below.
drop policy if exists "see own friendships" on public.lemon_friendships;
create policy "see own friendships" on public.lemon_friendships for select to authenticated
  using ((select auth.uid()) in (requester, addressee));

-- Shared files: sender and recipient see them; you can only send to friends, as yourself,
-- from your own storage folder; recipients mark them saved; either side can remove theirs.
drop policy if exists "see own files" on public.lemon_party_files;
create policy "see own files" on public.lemon_party_files for select to authenticated
  using ((select auth.uid()) in (sender, recipient));
drop policy if exists "send to friends" on public.lemon_party_files;
create policy "send to friends" on public.lemon_party_files for insert to authenticated
  with check (sender = (select auth.uid())
    and split_part(path, '/', 1) = (select auth.uid())::text
    and public.lemon_are_friends(sender, recipient));
drop policy if exists "mark saved" on public.lemon_party_files;
create policy "mark saved" on public.lemon_party_files for update to authenticated
  using (recipient = (select auth.uid())) with check (recipient = (select auth.uid()));
drop policy if exists "remove own files" on public.lemon_party_files;
create policy "remove own files" on public.lemon_party_files for delete to authenticated
  using ((select auth.uid()) in (sender, recipient));

-- Only the saved_at column can change after sending.
revoke update on public.lemon_party_files from authenticated, anon;
grant update (saved_at) on public.lemon_party_files to authenticated;
revoke all on public.lemon_profiles, public.lemon_friendships, public.lemon_party_files from anon;

-- Your friends and friend requests.
create or replace function public.lemon_my_friends()
returns table (friend_id uuid, username text, status text)
language sql stable security definer set search_path = '' as $$
  select p.id, p.username,
    case when f.accepted then 'friends' when f.addressee = auth.uid() then 'incoming' else 'outgoing' end
  from public.lemon_friendships f
  join public.lemon_profiles p on p.id = case when f.requester = auth.uid() then f.addressee else f.requester end
  where auth.uid() in (f.requester, f.addressee)
  order by f.accepted, lower(p.username);
$$;

-- Ask someone to be friends, or say yes if they already asked.
-- Returns 'requested', 'friends', 'already' or 'not_found'.
create or replace function public.lemon_add_friend(friend_username text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid;
begin
  if me is null then raise exception 'not signed in'; end if;
  select id into them from public.lemon_profiles where lower(username) = lower(friend_username);
  if them is null or them = me then return 'not_found'; end if;
  if public.lemon_are_friends(me, them) then return 'already'; end if;
  update public.lemon_friendships set accepted = true where requester = them and addressee = me;
  if found then return 'friends'; end if;
  insert into public.lemon_friendships (requester, addressee) values (me, them) on conflict do nothing;
  return 'requested';
end;
$$;

-- Unfriend, cancel a request, or say no to one.
create or replace function public.lemon_remove_friend(friend uuid) returns void
language sql security definer set search_path = '' as $$
  delete from public.lemon_friendships
  where (requester = auth.uid() and addressee = friend) or (requester = friend and addressee = auth.uid());
$$;

revoke execute on function public.lemon_are_friends(uuid, uuid), public.lemon_my_friends(), public.lemon_add_friend(text), public.lemon_remove_friend(uuid) from public, anon;
grant execute on function public.lemon_are_friends(uuid, uuid), public.lemon_my_friends(), public.lemon_add_friend(text), public.lemon_remove_friend(uuid) to authenticated;

-- File storage: private bucket, 50 MB a file. Each person uploads into a folder named
-- after their account; a recipient can download what was sent to them.
insert into storage.buckets (id, name, public, file_size_limit)
values ('lemon-party', 'lemon-party', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists "lemon party upload own" on storage.objects;
create policy "lemon party upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'lemon-party' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "lemon party read" on storage.objects;
create policy "lemon party read" on storage.objects for select to authenticated
  using (bucket_id = 'lemon-party' and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or exists (select 1 from public.lemon_party_files f where f.path = objects.name and f.recipient = (select auth.uid()))));
drop policy if exists "lemon party delete own" on storage.objects;
create policy "lemon party delete own" on storage.objects for delete to authenticated
  using (bucket_id = 'lemon-party' and (storage.foldername(name))[1] = (select auth.uid())::text);
