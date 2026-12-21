-- Этап 6.2: плагин «Почта» (IMAP/SMTP). Пароль приложения — только зашифрованный (AES-GCM на сервере).
-- Таблица закрыта от клиента полностью: читает и пишет только функция email (service role).
create table if not exists public.email_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  provider text not null default 'custom',
  imap_host text not null,
  smtp_host text,
  username text not null,
  pass_enc text not null,
  created_at timestamptz not null default now()
);
alter table public.email_accounts enable row level security;
revoke all on public.email_accounts from anon, authenticated;

-- user_plugins: разрешаем остальные плагины этапа 6 (вкл/выкл делает сам пользователь)
alter table public.user_plugins drop constraint if exists user_plugins_plugin_check;
alter table public.user_plugins add constraint user_plugins_plugin_check
  check (plugin in ('github', 'email', 'drive', 'figma', 'spotify', 'flutter', 'car'));
