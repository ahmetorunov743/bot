-- Оплата подписок через Google Play. Покупки проверяет и пишет только сервер (функция billing).
alter table public.profiles add column if not exists plan_source text not null default 'manual';
do $$ begin
  alter table public.profiles add constraint profiles_plan_source_check check (plan_source in ('manual', 'play'));
exception when duplicate_object then null; end $$;

create table if not exists public.play_purchases (
  purchase_token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id text not null,
  plan text not null check (plan in ('plus', 'pro')),
  state text not null,
  expires_at timestamptz,
  order_id text,
  test boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists play_purchases_user_idx on public.play_purchases (user_id);
alter table public.play_purchases enable row level security;
-- Клиенту таблица не нужна вообще: ни читать, ни писать
revoke all on public.play_purchases from anon, authenticated;
