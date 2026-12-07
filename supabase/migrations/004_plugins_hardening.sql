-- Применено в Supabase как koresh_plugins_and_hardening
revoke truncate, trigger, references on all tables in schema public from anon, authenticated;
revoke select, update, delete on public.reports from anon, authenticated;
revoke insert on public.reports from anon;
revoke all on public.messages, public.profiles, public.usage from anon;

update public.profiles set name = left(regexp_replace(name, '[\r\n\t]+', ' ', 'g'), 40) where name is not null and (length(name) > 40 or name ~ '[\r\n\t]');
alter table public.profiles drop constraint if exists profiles_name_sane;
alter table public.profiles add constraint profiles_name_sane check (name is null or (length(name) <= 40 and name !~ '[\r\n\t]'));

create table if not exists public.user_plugins (
  user_id uuid not null references auth.users(id) on delete cascade,
  plugin text not null check (plugin in ('github')),
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, plugin)
);
alter table public.user_plugins enable row level security;
create policy "own plugins read" on public.user_plugins for select to authenticated using ((select auth.uid()) = user_id);
create policy "own plugins insert" on public.user_plugins for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "own plugins update" on public.user_plugins for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
revoke all on public.user_plugins from anon, authenticated;
grant select on public.user_plugins to authenticated;
grant insert (user_id, plugin, enabled) on public.user_plugins to authenticated;
grant update (enabled) on public.user_plugins to authenticated;

create table if not exists public.github_tokens (
  user_id uuid primary key references auth.users(id) on delete cascade,
  login text,
  token_enc text not null,
  refresh_enc text,
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.github_tokens enable row level security;
create policy "no client access" on public.github_tokens as restrictive for all to public using (false) with check (false);
revoke all on public.github_tokens from anon, authenticated;
