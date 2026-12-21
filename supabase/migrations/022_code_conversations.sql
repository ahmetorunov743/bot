-- Этап 5: чаты Kimaro Код отдельно от обычных
alter table public.conversations add column if not exists kind text not null default 'chat';
alter table public.conversations drop constraint if exists conversations_kind_check;
alter table public.conversations add constraint conversations_kind_check check (kind in ('chat', 'code'));
create index if not exists conversations_user_kind_idx on public.conversations (user_id, kind, updated_at desc);
