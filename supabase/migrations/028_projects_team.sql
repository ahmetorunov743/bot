-- Проекты и «Команда»: большая задача делится на части, их параллельно делают ассистенты, потом общий отчёт.
-- Таблицы закрыты от приложения полностью, всё идёт через функцию team (она проверяет владельца и тариф).
create table if not exists public.projects (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80),
  instructions text not null default '' check (char_length(instructions) <= 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists projects_user_idx on public.projects (user_id, updated_at desc);

create table if not exists public.team_runs (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  task text not null check (char_length(task) between 1 and 4000),
  status text not null default 'planning' check (status in ('planning', 'running', 'writing', 'done', 'failed')),
  plan jsonb not null default '[]'::jsonb,   -- [{title, query, status: wait|work|done|fail, result, urls[]}]
  n_total int not null default 0,
  n_done int not null default 0,
  report text,
  error text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index if not exists team_runs_project_idx on public.team_runs (project_id, created_at desc);
create index if not exists team_runs_user_day_idx on public.team_runs (user_id, created_at desc);

alter table public.projects enable row level security;
alter table public.team_runs enable row level security;
revoke all on public.projects from anon, authenticated;
revoke all on public.team_runs from anon, authenticated;
