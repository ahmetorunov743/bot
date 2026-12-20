-- Этап 1: оплата v2.
-- * Режим запуска (флаг в app_config): пока включён — у всех минимум Plus, оплата скрыта.
-- * Google Play: годовые планы, пробный период, события от Google (RTDN).
-- * Stripe (только сайт): тариф Бизнес — места директоров и исполнителей в одной подписке.
-- Писать всё это может только сервер (service_role). Клиент видит только своё через my_billing().

-- ---------- настройки сервиса ----------
create table if not exists public.app_config (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.app_config enable row level security;
revoke all on public.app_config from anon, authenticated;
insert into public.app_config (key, value) values ('launch_mode', 'false'::jsonb) on conflict (key) do nothing;

-- Публично отдаём только безопасные флаги (никаких лимитов и цен)
create or replace function public.public_config()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'launch_mode', coalesce((select value from public.app_config where key = 'launch_mode'), 'false'::jsonb)
  );
$$;
revoke all on function public.public_config() from public, anon;
grant execute on function public.public_config() to authenticated;

-- ---------- тарифы ----------
alter table public.profiles drop constraint if exists profiles_plan_check;
alter table public.profiles add constraint profiles_plan_check
  check (plan in ('free', 'plus', 'pro', 'business_director', 'business_member'));
alter table public.profiles drop constraint if exists profiles_plan_source_check;
alter table public.profiles add constraint profiles_plan_source_check
  check (plan_source in ('manual', 'play', 'stripe'));

-- ---------- Google Play ----------
alter table public.play_purchases add column if not exists base_plan_id text;
alter table public.play_purchases add column if not exists offer_id text;
alter table public.play_purchases add column if not exists auto_renewing boolean;
alter table public.play_purchases add column if not exists trial boolean not null default false;

-- Журнал событий оплаты (Google и Stripe): защита от повторной обработки и разбор полётов
create table if not exists public.billing_events (
  id text primary key,
  source text not null check (source in ('play', 'stripe')),
  type text not null,
  user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists billing_events_created_idx on public.billing_events (created_at);
alter table public.billing_events enable row level security;
revoke all on public.billing_events from anon, authenticated;

-- ---------- Stripe: подписка Бизнес ----------
create table if not exists public.stripe_customers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  customer_id text not null unique,
  created_at timestamptz not null default now()
);
alter table public.stripe_customers enable row level security;
revoke all on public.stripe_customers from anon, authenticated;

create table if not exists public.stripe_subscriptions (
  subscription_id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade, -- главный (владелец компании)
  customer_id text not null,
  status text not null,
  interval text not null check (interval in ('month', 'year')),
  director_seats int not null default 0 check (director_seats >= 0),
  member_seats int not null default 0 check (member_seats >= 0),
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  updated_at timestamptz not null default now()
);
create index if not exists stripe_subscriptions_user_idx on public.stripe_subscriptions (user_id);
alter table public.stripe_subscriptions enable row level security;
revoke all on public.stripe_subscriptions from anon, authenticated;

-- ---------- что видит сам юзер ----------
create or replace function public.my_billing()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'plan', p.plan,
    'plan_until', p.plan_until,
    'source', p.plan_source,
    'play', (
      select jsonb_build_object('product', pp.product_id, 'base_plan', pp.base_plan_id, 'trial', pp.trial,
                                'auto_renewing', pp.auto_renewing, 'expires_at', pp.expires_at)
      from public.play_purchases pp
      where pp.user_id = p.id and pp.expires_at > now()
        and pp.state in ('SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD', 'SUBSCRIPTION_STATE_CANCELED')
      order by pp.expires_at desc limit 1
    ),
    'business', (
      select jsonb_build_object('status', s.status, 'interval', s.interval, 'directors', s.director_seats,
                                'members', s.member_seats, 'period_end', s.current_period_end,
                                'cancel_at_period_end', s.cancel_at_period_end)
      from public.stripe_subscriptions s
      where s.user_id = p.id
      order by s.updated_at desc limit 1
    )
  )
  from public.profiles p
  where p.id = (select auth.uid());
$$;
revoke all on function public.my_billing() from public, anon;
grant execute on function public.my_billing() to authenticated;

-- Чистка журнала событий раз в месяц (храним год)
select cron.schedule('kimaro-billing-events-cleanup', '17 4 2 * *',
  $c$ delete from public.billing_events where created_at < now() - interval '13 months'; $c$);
