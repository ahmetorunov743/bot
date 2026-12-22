-- Проверка обновлений: min_build — ниже этой сборки приложение не пускает (глобальное обновление),
-- latest_build — свежая сборка, старым показываем мягкую плашку «есть обновление».
-- Менять: Supabase → Table Editor → app_config → строка app_version.
insert into public.app_config (key, value) values ('app_version', '{"min_build": 0, "latest_build": 24}'::jsonb)
on conflict (key) do nothing;

-- Отдаём только эти два числа — и до входа в аккаунт тоже
create or replace function public.app_version()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'min_build', coalesce(((select value from public.app_config where key = 'app_version') ->> 'min_build')::int, 0),
    'latest_build', coalesce(((select value from public.app_config where key = 'app_version') ->> 'latest_build')::int, 0)
  );
$$;
revoke all on function public.app_version() from public;
grant execute on function public.app_version() to anon, authenticated;
