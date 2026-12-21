-- Этап 4.3: заявки на МТО, ставки сотрудников, правила учёта (в companies.rules), отчёты считаются на лету.
-- Как и раньше: таблицы закрыты от приложения, доступ только через функцию business.

-- Заявка: исполнитель → одобряет директор исполнительного отдела → склад закупает и передаёт.
create table if not exists public.biz_requests (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  author_id uuid not null references public.company_members(id) on delete cascade,
  department_id uuid references public.departments(id) on delete set null,
  project_id uuid references public.biz_projects(id) on delete set null,
  items text not null check (char_length(items) between 1 and 2000),
  needed_by date,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected', 'purchasing', 'delivered', 'cancelled')),
  approver_id uuid references public.company_members(id) on delete set null,
  decided_at timestamptz,
  reject_reason text check (char_length(reject_reason) <= 500),
  warehouse_id uuid references public.company_members(id) on delete set null,
  warehouse_note text check (char_length(warehouse_note) <= 500),
  delivered_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists biz_requests_company_idx on public.biz_requests (company_id, created_at desc);
create index if not exists biz_requests_author_idx on public.biz_requests (author_id, created_at desc);
alter table public.biz_requests enable row level security;
revoke all on public.biz_requests from anon, authenticated;

-- Ставка сотрудника: в час и/или в день. Вписывает бухгалтерия (или главный).
create table if not exists public.biz_rates (
  member_id uuid primary key references public.company_members(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  hourly numeric(12, 2) check (hourly >= 0 and hourly <= 100000),
  daily numeric(12, 2) check (daily >= 0 and daily <= 1000000),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
create index if not exists biz_rates_company_idx on public.biz_rates (company_id);
alter table public.biz_rates enable row level security;
revoke all on public.biz_rates from anon, authenticated;
