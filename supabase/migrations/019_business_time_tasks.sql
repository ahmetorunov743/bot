-- Этап 4.2: проекты с локацией, отметки прихода/ухода, задачи.
-- Как и в 4.1: таблицы закрыты от приложения, доступ только через функцию business.

create table if not exists public.biz_projects (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  department_id uuid references public.departments(id) on delete set null, -- пусто = для всей компании
  name text not null check (char_length(name) between 1 and 80),
  address text check (char_length(address) <= 200),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  radius_m int not null default 150 check (radius_m between 30 and 2000),
  active boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists biz_projects_company_idx on public.biz_projects (company_id);
alter table public.biz_projects enable row level security;
revoke all on public.biz_projects from anon, authenticated;

-- Отметки: каждый отмечается сам за себя. Открытая смена — check_out пустой (одна на человека).
create table if not exists public.biz_time (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  member_id uuid not null references public.company_members(id) on delete cascade,
  project_id uuid references public.biz_projects(id) on delete set null,
  check_in timestamptz not null default now(),
  check_out timestamptz,
  in_lat double precision, in_lng double precision, in_dist_m int,
  out_lat double precision, out_lng double precision, out_dist_m int,
  closed_by uuid references auth.users(id) on delete set null, -- если смену закрыл директор
  check (check_out is null or check_out >= check_in)
);
create unique index if not exists biz_time_open_uidx on public.biz_time (member_id) where check_out is null;
create index if not exists biz_time_member_idx on public.biz_time (member_id, check_in desc);
create index if not exists biz_time_company_idx on public.biz_time (company_id, check_in desc);
alter table public.biz_time enable row level security;
revoke all on public.biz_time from anon, authenticated;

create table if not exists public.biz_tasks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  assignee_id uuid not null references public.company_members(id) on delete cascade,
  creator_id uuid references public.company_members(id) on delete set null,
  title text not null check (char_length(title) between 1 and 200),
  details text check (char_length(details) <= 2000),
  period text not null default 'day' check (period in ('day', 'week', 'month')),
  due date not null default current_date,
  done_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists biz_tasks_assignee_idx on public.biz_tasks (assignee_id, due);
create index if not exists biz_tasks_company_idx on public.biz_tasks (company_id, due);
alter table public.biz_tasks enable row level security;
revoke all on public.biz_tasks from anon, authenticated;
