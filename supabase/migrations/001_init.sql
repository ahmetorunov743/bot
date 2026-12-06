-- Профиль юзера: как звать, можно ли материться, что кореш про него помнит
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text,
  mat boolean not null default true,
  facts text not null default '',
  is_premium boolean not null default false,
  created_at timestamptz not null default now()
);

-- История переписки
create table public.messages (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('user', 'assistant')),
  content text not null,
  created_at timestamptz not null default now()
);
create index messages_user_created_idx on public.messages (user_id, created_at desc);

-- Счётчик сообщений в день (лимит для бесплатных)
create table public.usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null default current_date,
  count int not null default 0,
  primary key (user_id, day)
);

-- Жалобы на ответы (обязательно для Google Play)
create table public.reports (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  message_id bigint references public.messages(id) on delete set null,
  reason text,
  created_at timestamptz not null default now()
);
create index reports_user_idx on public.reports (user_id);
create index reports_message_idx on public.reports (message_id);

alter table public.profiles enable row level security;
alter table public.messages enable row level security;
alter table public.usage enable row level security;
alter table public.reports enable row level security;

-- Юзер видит и правит только своё
create policy "own profile read" on public.profiles for select to authenticated using ((select auth.uid()) = id);
create policy "own profile insert" on public.profiles for insert to authenticated with check ((select auth.uid()) = id);
create policy "own profile update" on public.profiles for update to authenticated using ((select auth.uid()) = id) with check ((select auth.uid()) = id);
create policy "own messages read" on public.messages for select to authenticated using ((select auth.uid()) = user_id);
create policy "own messages delete" on public.messages for delete to authenticated using ((select auth.uid()) = user_id);
create policy "own usage read" on public.usage for select to authenticated using ((select auth.uid()) = user_id);
create policy "own reports insert" on public.reports for insert to authenticated with check ((select auth.uid()) = user_id);

-- Премиум юзер сам себе включить не может: колонку is_premium меняет только сервер
revoke insert, update on public.profiles from authenticated, anon;
grant insert (id, name, mat) on public.profiles to authenticated;
grant update (id, name, mat) on public.profiles to authenticated; -- id нужен для upsert, RLS не даст сменить на чужой
revoke insert, update on public.messages from authenticated, anon;
revoke insert, update, delete on public.usage from authenticated, anon;

-- Атомарно +1 к счётчику, возвращает новое значение (зовёт только сервер)
create or replace function public.bump_usage(p_user uuid)
returns int
language sql
security definer
set search_path = ''
as $$
  insert into public.usage (user_id, day, count) values (p_user, current_date, 1)
  on conflict (user_id, day) do update set count = public.usage.count + 1
  returning count;
$$;
revoke execute on function public.bump_usage(uuid) from public, anon, authenticated;
