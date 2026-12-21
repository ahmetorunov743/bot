-- Этап 4.4: данные компании «локально на ПК» через сайт (папка в Chrome).
-- Чат кладёт вопрос в biz_file_queries и шлёт событие в приватный канал bizfiles:<company_id>.
-- Вкладка Kimaro у главного/генерального ищет по папке и отвечает через функцию business.
alter table public.companies add column if not exists local_seen_at timestamptz;

create table if not exists public.biz_file_queries (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  asker_user uuid not null,
  q text not null check (char_length(q) <= 500),
  answer text,
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
create index if not exists biz_file_queries_company_idx on public.biz_file_queries (company_id, created_at desc);
alter table public.biz_file_queries enable row level security;
revoke all on public.biz_file_queries from anon, authenticated;

-- Кто может держать папку (и слышать вопросы): главный и генеральный своей компании
create or replace function public.biz_can_host(p_topic text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.company_members m
    where m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'ceo')
      and p_topic = 'bizfiles:' || m.company_id::text
  );
$$;
revoke all on function public.biz_can_host(text) from public, anon;
grant execute on function public.biz_can_host(text) to authenticated;

drop policy if exists "bizfiles hosts receive" on realtime.messages;
create policy "bizfiles hosts receive" on realtime.messages
  for select to authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and realtime.topic() like 'bizfiles:%'
    and public.biz_can_host(realtime.topic())
  );

select cron.schedule('kimaro-bizfiles-cleanup', '23 3 * * *',
  $c$ delete from public.biz_file_queries where created_at < now() - interval '2 days'; $c$);
