-- Применено как миграции koresh_conversations + koresh_conversations_hardening
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null default 'Новый чат' check (char_length(title) between 1 and 80),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index conversations_user_updated_idx on public.conversations (user_id, updated_at desc);

alter table public.messages add column conversation_id uuid references public.conversations(id) on delete cascade;
-- старые сообщения каждого юзера -> «Старый чат»
with u as (select user_id, min(created_at) c, max(created_at) m from public.messages group by user_id),
ins as (insert into public.conversations (user_id, title, created_at, updated_at)
        select user_id, 'Старый чат', c, m from u returning id, user_id)
update public.messages msg set conversation_id = ins.id from ins where msg.user_id = ins.user_id;
alter table public.messages alter column conversation_id set not null;
create index messages_conv_created_idx on public.messages (conversation_id, created_at desc);

alter table public.conversations enable row level security;
create policy "own conversations read"   on public.conversations for select to authenticated using ((select auth.uid()) = user_id);
create policy "own conversations insert" on public.conversations for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "own conversations update" on public.conversations for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "own conversations delete" on public.conversations for delete to authenticated using ((select auth.uid()) = user_id);
revoke all on public.conversations from anon, authenticated;
grant select, delete on public.conversations to authenticated;
grant insert (id, user_id, title) on public.conversations to authenticated;
grant update (title) on public.conversations to authenticated;

-- hardening по get_advisors
create policy "no client access" on public.global_usage as restrictive for all to anon, authenticated using (false) with check (false);
create policy "no client access" on public.minute_usage as restrictive for all to anon, authenticated using (false) with check (false);
-- + cron 'koresh-cleanup' теперь ещё удаляет пустые диалоги старше 90 дней
