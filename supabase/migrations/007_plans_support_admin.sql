-- 0.4.0: подписки Free / Plus / Pro, месячный бюджет токенов, техподдержка и жалобы с категориями,
-- админка (только для тех, кто в таблице admins), бан пользователей.
-- Применяется одной миграцией вместе с 005 и 006.

-- ---------- Подписки ----------
alter table public.profiles add column if not exists plan text not null default 'free';
alter table public.profiles add column if not exists plan_until timestamptz;
alter table public.profiles add column if not exists banned boolean not null default false;
do $$ begin
  alter table public.profiles add constraint profiles_plan_check check (plan in ('free', 'plus', 'pro'));
exception when duplicate_object then null; end $$;
-- Клиент может менять только name и mat (гранты по колонкам из 001), plan/banned — только сервер.

-- Расход за месяц в «токенах» (взвешено по цене: звонок и умная модель дороже)
create table if not exists public.plan_usage (
  user_id uuid not null references auth.users on delete cascade,
  month date not null,
  tokens bigint not null default 0,
  voice_seconds int not null default 0,
  primary key (user_id, month)
);
alter table public.plan_usage enable row level security;
revoke all on public.plan_usage from anon, authenticated;
grant select on public.plan_usage to authenticated;
drop policy if exists "own plan usage read" on public.plan_usage;
create policy "own plan usage read" on public.plan_usage for select to authenticated using ((select auth.uid()) = user_id);

create or replace function public.bump_tokens(p_user uuid, p_tokens bigint, p_voice int default 0)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare t bigint;
begin
  insert into public.plan_usage (user_id, month, tokens, voice_seconds)
  values (p_user, date_trunc('month', now())::date, greatest(p_tokens, 0), greatest(p_voice, 0))
  on conflict (user_id, month) do update
    set tokens = greatest(public.plan_usage.tokens + p_tokens, 0),
        voice_seconds = public.plan_usage.voice_seconds + greatest(p_voice, 0)
  returning tokens into t;
  return t;
end $$;
revoke execute on function public.bump_tokens(uuid, bigint, int) from public, anon, authenticated;

-- ---------- Жалобы и техподдержка ----------
alter table public.reports add column if not exists category text;
alter table public.reports add column if not exists comment text;
alter table public.reports add column if not exists status text not null default 'new';
alter table public.reports add column if not exists resolved_at timestamptz;
alter table public.reports add column if not exists admin_note text;
do $$ begin
  alter table public.reports add constraint reports_category_check
    check (category is null or category in ('rude', 'wrong', 'dangerous', 'misunderstood', 'voice', 'bug', 'payment', 'idea', 'support', 'other'));
  alter table public.reports add constraint reports_comment_len check (comment is null or char_length(comment) <= 2000);
  alter table public.reports add constraint reports_reason_len check (reason is null or char_length(reason) <= 100);
  alter table public.reports add constraint reports_status_check check (status in ('new', 'seen', 'resolved'));
exception when duplicate_object then null; end $$;
revoke insert on public.reports from authenticated;
grant insert (user_id, message_id, reason, category, comment) on public.reports to authenticated;
-- Жалоба только от себя и только на своё сообщение (или без сообщения — обращение в поддержку)
drop policy if exists "own reports insert" on public.reports;
create policy "own reports insert" on public.reports for insert to authenticated with check (
  (select auth.uid()) = user_id
  and (message_id is null or exists (select 1 from public.messages m where m.id = message_id and m.user_id = (select auth.uid())))
);
-- Антиспам: не больше 20 обращений в сутки с одного аккаунта
create or replace function public.reports_rate_limit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.reports where user_id = new.user_id and created_at > now() - interval '1 day') >= 20 then
    raise exception 'too many reports';
  end if;
  new.status := 'new'; new.resolved_at := null; new.admin_note := null;
  return new;
end $$;
revoke execute on function public.reports_rate_limit() from public, anon, authenticated;
drop trigger if exists reports_rate_limit on public.reports;
create trigger reports_rate_limit before insert on public.reports for each row execute function public.reports_rate_limit();
create index if not exists reports_created_idx on public.reports (created_at desc);

-- ---------- Админы ----------
create table if not exists public.admins (
  user_id uuid primary key references auth.users on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;
drop policy if exists "no client access" on public.admins;
create policy "no client access" on public.admins as restrictive for all to anon, authenticated using (false) with check (false);

-- Поиск юзера по почте — только для сервера (функция admin)
create or replace function public.admin_find_user(p_email text)
returns table (id uuid, email text, created_at timestamptz)
language sql security definer set search_path = '' as $$
  select u.id, u.email::text, u.created_at from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1;
$$;
revoke execute on function public.admin_find_user(text) from public, anon, authenticated;

-- Чистим счётчики старше года
select cron.schedule('koresh-plan-usage-cleanup', '41 3 1 * *', $c$ delete from public.plan_usage where month < (now() - interval '13 months')::date; $c$);
