-- Этап 6.3: плагин «Google Диск» (права drive.file — только файлы, которые пользователь сам выбрал или создал Kimaro).
-- Токены — только зашифрованные; таблица закрыта от клиента, работает только функция drive (service role).
create table if not exists public.drive_tokens (
  user_id uuid primary key references auth.users(id) on delete cascade,
  google_email text,
  token_enc text not null,
  refresh_enc text,
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.drive_tokens enable row level security;
revoke all on public.drive_tokens from anon, authenticated;
