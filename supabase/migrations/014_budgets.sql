-- Этап 2: внутренние бюджеты в долларах себестоимости.
-- Все цифры — в app_config.plans (правится без кода). Клиенту и боту цифры не отдаются.

insert into public.app_config (key, value) values ('plans', '{
  "window_hours": 4.5,
  "window_share": 0.1,
  "max_file_mb": 50,
  "plans": {
    "free":              {"budget_usd": 1,  "images": 10,  "storage_mb": 30},
    "plus":              {"budget_usd": 4,  "images": 40,  "storage_mb": 200},
    "pro":               {"budget_usd": 12, "images": 100, "storage_mb": 700},
    "business_director": {"budget_usd": 20, "images": 100, "storage_mb": 1024},
    "business_member":   {"budget_usd": 9,  "images": 50,  "storage_mb": 500}
  },
  "prices_per_mtok": {
    "claude-haiku-5-5":  {"in": 0.10, "out": 0.50, "cache_read": 0.01, "cache_write": 0.125},
    "claude-sonnet-5-5": {"in": 2,    "out": 10,   "cache_read": 0.10, "cache_write": 2.5},
    "claude-opus-5-5":   {"in": 4,    "out": 20,   "cache_read": 0.20, "cache_write": 5}
  },
  "unit_usd": {"image": 0.04, "search": 0.01, "tts_chunk": 0.01, "voice_min": 0.025}
}'::jsonb)
on conflict (key) do nothing;

-- Журнал расходов: каждый запрос с моделью, токенами и ценой
create table if not exists public.usage_log (
  id bigserial primary key,
  user_id uuid not null references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  plan text not null,
  kind text not null,          -- chat | doc | image | search | tts | voice | title | facts
  model text,
  tokens_in integer not null default 0,
  tokens_out integer not null default 0,
  cost_usd numeric(12,6) not null default 0
);
create index if not exists usage_log_user_time on public.usage_log (user_id, created_at desc);
create index if not exists usage_log_time on public.usage_log (created_at desc);
alter table public.usage_log enable row level security;
revoke all on public.usage_log from anon, authenticated;

-- Бюджет за месяц + текущая порция (окно ~4,5 ч с первого расхода)
create table if not exists public.budget_usage (
  user_id uuid not null references auth.users on delete cascade,
  month date not null,
  spent_usd numeric(12,6) not null default 0,
  window_start timestamptz,
  window_spent numeric(12,6) not null default 0,
  images integer not null default 0,
  primary key (user_id, month)
);
alter table public.budget_usage enable row level security;
revoke all on public.budget_usage from anon, authenticated;

-- Состояние бюджета (окно, вышедшее по времени, считается пустым)
create or replace function public.budget_status(p_user uuid, p_window_hours numeric)
returns table(month_spent numeric, window_spent numeric, window_ends timestamptz, images integer)
language sql stable security definer set search_path = '' as $$
  select coalesce(b.spent_usd, 0),
         case when b.window_start is null or b.window_start + make_interval(secs => p_window_hours * 3600) <= now()
              then 0 else b.window_spent end,
         case when b.window_start is null or b.window_start + make_interval(secs => p_window_hours * 3600) <= now()
              then null else b.window_start + make_interval(secs => p_window_hours * 3600) end,
         coalesce(b.images, 0)
  from (select 1) one
  left join public.budget_usage b on b.user_id = p_user and b.month = date_trunc('month', now() at time zone 'utc')::date;
$$;

-- Списание: атомарно двигает месяц, окно и картинки, пишет журнал
create or replace function public.budget_spend(
  p_user uuid, p_cost numeric, p_window_hours numeric, p_plan text, p_kind text,
  p_model text default null, p_in integer default 0, p_out integer default 0, p_images integer default 0)
returns void language plpgsql security definer set search_path = '' as $$
declare m date := date_trunc('month', now() at time zone 'utc')::date; c numeric := greatest(coalesce(p_cost, 0), 0);
begin
  insert into public.budget_usage as b (user_id, month, spent_usd, window_start, window_spent, images)
  values (p_user, m, c, now(), c, greatest(p_images, 0))
  on conflict (user_id, month) do update set
    spent_usd = b.spent_usd + c,
    images = b.images + greatest(p_images, 0),
    window_spent = case when b.window_start is null or b.window_start + make_interval(secs => p_window_hours * 3600) <= now()
                        then c else b.window_spent + c end,
    window_start = case when b.window_start is null or b.window_start + make_interval(secs => p_window_hours * 3600) <= now()
                        then now() else b.window_start end;
  insert into public.usage_log (user_id, plan, kind, model, tokens_in, tokens_out, cost_usd)
  values (p_user, coalesce(p_plan, 'free'), p_kind, p_model, greatest(p_in, 0), greatest(p_out, 0), c);
end $$;

revoke all on function public.budget_status(uuid, numeric) from public, anon, authenticated;
revoke all on function public.budget_spend(uuid, numeric, numeric, text, text, text, integer, integer, integer) from public, anon, authenticated;
grant execute on function public.budget_status(uuid, numeric) to service_role;
grant execute on function public.budget_spend(uuid, numeric, numeric, text, text, text, integer, integer, integer) to service_role;

-- Уровень запаса для экрана подписки — без цифр: ok | low | out (+ когда обновится порция)
create or replace function public.my_allowance()
returns table(level text, window_ends timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; pl text; budget numeric; share numeric; hrs numeric; s record; launch boolean;
begin
  if auth.uid() is null then return; end if;
  select value into cfg from public.app_config where key = 'plans';
  select coalesce((select value = 'true'::jsonb from public.app_config where key = 'launch_mode'), false) into launch;
  select case
    when p.banned then 'free'
    when p.plan in ('plus','pro','business_director','business_member')
         and (p.plan_until is null or p.plan_until > now()) then p.plan
    when p.is_premium then 'pro'
    when launch then 'plus' else 'free' end
  into pl from public.profiles p where p.id = auth.uid();
  pl := coalesce(pl, 'free');
  budget := coalesce((cfg #>> array['plans', pl, 'budget_usd'])::numeric, 1);
  share := coalesce((cfg ->> 'window_share')::numeric, 0.1);
  hrs := coalesce((cfg ->> 'window_hours')::numeric, 4.5);
  select * into s from public.budget_status(auth.uid(), hrs);
  if s.month_spent >= budget then
    return query select 'out_month'::text, null::timestamptz;
  elsif s.window_spent >= budget * share then
    return query select 'out_window'::text, s.window_ends;
  elsif s.month_spent >= budget * 0.8 or s.window_spent >= budget * share * 0.8 then
    return query select 'low'::text, s.window_ends;
  else
    return query select 'ok'::text, null::timestamptz;
  end if;
end $$;
revoke all on function public.my_allowance() from public, anon;
grant execute on function public.my_allowance() to authenticated;

-- Хранилище: сколько байт у юзера во всех его папках
create or replace function public.storage_used(p_user uuid)
returns bigint language sql stable security definer set search_path = '' as $$
  select coalesce(sum((o.metadata ->> 'size')::bigint), 0)
  from storage.objects o
  where o.bucket_id in ('uploads', 'images', 'outputs') and (storage.foldername(o.name))[1] = p_user::text;
$$;
revoke all on function public.storage_used(uuid) from public, anon, authenticated;
grant execute on function public.storage_used(uuid) to service_role;

-- Можно ли текущему юзеру грузить ещё (квота по тарифу)
create or replace function public.storage_ok()
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; pl text; quota numeric; launch boolean;
begin
  if auth.uid() is null then return false; end if;
  select value into cfg from public.app_config where key = 'plans';
  select coalesce((select value = 'true'::jsonb from public.app_config where key = 'launch_mode'), false) into launch;
  select case
    when p.banned then 'free'
    when p.plan in ('plus','pro','business_director','business_member')
         and (p.plan_until is null or p.plan_until > now()) then p.plan
    when p.is_premium then 'pro'
    when launch then 'plus' else 'free' end
  into pl from public.profiles p where p.id = auth.uid();
  quota := coalesce((cfg #>> array['plans', coalesce(pl, 'free'), 'storage_mb'])::numeric, 0) * 1048576;
  return public.storage_used(auth.uid()) < quota;
end $$;
revoke all on function public.storage_ok() from public, anon;
grant execute on function public.storage_ok() to authenticated;

-- Загрузка: своя папка, не анонимно, и квота не выбрана
drop policy if exists "koresh uploads insert own" on storage.objects;
create policy "koresh uploads insert own" on storage.objects for insert to authenticated
  with check (bucket_id = 'uploads' and (storage.foldername(name))[1] = (select auth.uid())::text
              and coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false
              and public.storage_ok());

-- Максимальный размер файла — 50 МБ
update storage.buckets set file_size_limit = 52428800 where id = 'uploads';

-- Журнал храним 13 месяцев
select cron.schedule('kimaro-usage-log-cleanup', '27 4 3 * *',
  $c$ delete from public.usage_log where created_at < now() - interval '13 months';
      delete from public.budget_usage where month < (now() - interval '13 months')::date; $c$);

-- (применено отдельной миграцией 015_cost_summary)
create or replace function public.cost_summary()
returns table(plan text, kind text, requests bigint, cost_usd numeric)
language sql stable security definer set search_path = '' as $$
  select l.plan, l.kind, count(*), round(sum(l.cost_usd), 4)
  from public.usage_log l
  where l.created_at >= date_trunc('month', now() at time zone 'utc')
  group by 1, 2 order by 4 desc;
$$;
revoke all on function public.cost_summary() from public, anon, authenticated;
grant execute on function public.cost_summary() to service_role;
