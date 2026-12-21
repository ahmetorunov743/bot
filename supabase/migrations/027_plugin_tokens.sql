-- Этап 6.4: токены Figma и Spotify. Только зашифрованные, клиенту таблица закрыта полностью.
create table if not exists public.plugin_tokens (
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null check (provider in ('figma', 'spotify')),
  account text,
  token_enc text not null,
  refresh_enc text,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (user_id, provider)
);
alter table public.plugin_tokens enable row level security;
revoke all on public.plugin_tokens from anon, authenticated;
