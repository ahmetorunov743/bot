-- Этап 6.3: файлы компании на Google Диске — отдельный список, который выбрал главный.
-- Поиск для сотрудников идёт ТОЛЬКО по этим файлам, личные файлы главного не видны.
alter table public.companies add column if not exists drive_files jsonb not null default '[]'::jsonb;
