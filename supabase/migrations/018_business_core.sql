-- Этап 4.1: Бизнес — компания, отделы, роли, приглашения.
-- Все таблицы закрыты от приложения: читать и менять их можно только через функцию business (служебный ключ),
-- которая сама проверяет роль. Тариф сотрудникам раздаёт biz_sync().

alter table public.profiles drop constraint if exists profiles_plan_source_check;
alter table public.profiles add constraint profiles_plan_source_check
  check (plan_source in ('manual', 'play', 'stripe', 'business'));

create table if not exists public.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 80),
  payer_id uuid not null references auth.users(id) on delete cascade, -- кто платит в Stripe
  owner_id uuid references auth.users(id) on delete set null,          -- главный: раздаёт роли, создаёт отделы
  data_source text not null default 'drive' check (data_source in ('drive', 'local')),
  rules jsonb not null default '{}'::jsonb,                             -- правила учёта (этап 4.3)
  created_at timestamptz not null default now(),
  owner_changed_at timestamptz
);
create unique index if not exists companies_payer_uidx on public.companies (payer_id);
alter table public.companies enable row level security;
revoke all on public.companies from anon, authenticated;

create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  kind text not null default 'other' check (kind in ('exec', 'sales', 'warehouse', 'accounting', 'hr', 'other')),
  created_at timestamptz not null default now()
);
create index if not exists departments_company_idx on public.departments (company_id);
alter table public.departments enable row level security;
revoke all on public.departments from anon, authenticated;

-- Роли: owner — главный; ceo — генеральный директор; director — директор отдела; member — исполнитель.
-- Места: owner/ceo/director занимают место директора, member — место исполнителя.
create table if not exists public.company_members (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid references auth.users(id) on delete cascade,  -- пусто, пока приглашение не принято
  email text not null check (email = lower(email) and char_length(email) between 3 and 254),
  role text not null check (role in ('owner', 'ceo', 'director', 'member')),
  department_id uuid references public.departments(id) on delete set null,
  title text check (char_length(title) <= 60),
  status text not null default 'invited' check (status in ('invited', 'active')),
  invited_at timestamptz not null default now(),
  joined_at timestamptz
);
create unique index if not exists company_members_email_uidx on public.company_members (company_id, email);
create unique index if not exists company_members_user_uidx on public.company_members (user_id) where user_id is not null; -- одна компания на человека
create index if not exists company_members_dept_idx on public.company_members (department_id);
create index if not exists company_members_email_idx on public.company_members (email);
alter table public.company_members enable row level security;
revoke all on public.company_members from anon, authenticated;

-- Тариф одного человека по его месту в компании (или откат на Google Play / Free)
create or replace function public.biz_apply_user(p_user uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  m record;
  sub_end timestamptz;
  play record;
  is_member boolean;
begin
  select cm.role, c.payer_id into m
  from public.company_members cm join public.companies c on c.id = cm.company_id
  where cm.user_id = p_user and cm.status = 'active';
  is_member := found;

  if is_member then
    select max(s.current_period_end) into sub_end from public.stripe_subscriptions s
    where s.user_id = m.payer_id and s.status in ('active', 'trialing', 'past_due') and s.current_period_end > now();
  end if;

  if is_member and sub_end is not null then
    update public.profiles set
      plan = case when m.role = 'member' then 'business_member' else 'business_director' end,
      plan_until = sub_end + interval '3 days',
      plan_source = 'business'
    where id = p_user and plan_source <> 'stripe';
    return;
  end if;

  -- Места больше нет: убираем бизнес-тариф, если он был выдан компанией
  select pp.plan, pp.expires_at into play from public.play_purchases pp
  where pp.user_id = p_user and pp.expires_at > now()
    and pp.state in ('SUBSCRIPTION_STATE_ACTIVE', 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD', 'SUBSCRIPTION_STATE_CANCELED')
  order by (pp.plan = 'pro') desc, pp.expires_at desc limit 1;
  update public.profiles set
    plan = coalesce(play.plan, 'free'),
    plan_until = case when play.plan is null then null else play.expires_at + interval '3 days' end,
    plan_source = case when play.plan is null then 'manual' else 'play' end
  where id = p_user and plan_source = 'business';
end $$;

-- Пересчитать тарифы всей компании плательщика (после оплаты, отмены, смены мест)
create or replace function public.biz_sync(p_payer uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in select cm.user_id from public.company_members cm join public.companies c on c.id = cm.company_id
           where c.payer_id = p_payer and cm.user_id is not null loop
    perform public.biz_apply_user(r.user_id);
  end loop;
end $$;

create or replace function public.biz_sync_trigger()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.biz_sync(new.user_id);
  return new;
end $$;
drop trigger if exists stripe_subscriptions_biz_sync on public.stripe_subscriptions;
create trigger stripe_subscriptions_biz_sync after insert or update on public.stripe_subscriptions
  for each row execute function public.biz_sync_trigger();

revoke all on function public.biz_apply_user(uuid) from public, anon, authenticated;
revoke all on function public.biz_sync(uuid) from public, anon, authenticated;
revoke all on function public.biz_sync_trigger() from public, anon, authenticated;
