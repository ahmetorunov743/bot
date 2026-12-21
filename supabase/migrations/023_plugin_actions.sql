-- Этап 6: действия плагинов, которые меняют что-то у пользователя (GitHub, почта).
-- Сначала запись «ждёт подтверждения», выполняется только после «да». Это же — журнал действий.
create table if not exists public.plugin_actions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  plugin text not null check (plugin in ('github', 'email', 'drive', 'figma', 'spotify')),
  kind text not null check (char_length(kind) <= 40),
  summary text not null check (char_length(summary) <= 2000),
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'pending' check (status in ('pending', 'done', 'failed', 'rejected', 'expired')),
  result text,
  conversation_id uuid,
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
create index if not exists plugin_actions_user_idx on public.plugin_actions (user_id, created_at desc);
alter table public.plugin_actions enable row level security;
revoke all on public.plugin_actions from anon, authenticated;
grant select (id, plugin, kind, summary, status, result, conversation_id, created_at, decided_at) on public.plugin_actions to authenticated;
drop policy if exists "own plugin actions" on public.plugin_actions;
create policy "own plugin actions" on public.plugin_actions for select to authenticated using (user_id = auth.uid());

-- Неподтверждённое за сутки — просрочено; содержимое (файлы, письма) после решения не храним
select cron.schedule('kimaro-plugin-actions-expire', '41 * * * *',
  $c$ update public.plugin_actions set status = 'expired', payload = '{}'::jsonb, decided_at = now()
      where status = 'pending' and created_at < now() - interval '24 hours'; $c$);
