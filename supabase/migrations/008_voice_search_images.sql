-- 0.5.0: выбор голоса и модели, суточные лимиты на поиск и картинки, хранилище картинок.

-- ---------- Настройки юзера ----------
alter table public.profiles add column if not exists voice text not null default 'm_low';
alter table public.profiles add column if not exists model_pref text not null default 'best';
do $$ begin
  alter table public.profiles add constraint profiles_voice_check check (voice in ('m_low', 'm_high', 'f_low', 'f_high'));
  alter table public.profiles add constraint profiles_model_pref_check check (model_pref in ('best', 'fast'));
exception when duplicate_object then null; end $$;
-- Клиент меняет только своё имя, мат, голос и модель (plan/banned — только сервер)
grant update (voice, model_pref) on public.profiles to authenticated;

-- ---------- Суточные счётчики функций (поиск, картинки) ----------
create table if not exists public.feature_usage (
  user_id uuid not null references auth.users on delete cascade,
  day date not null,
  feature text not null check (feature in ('search', 'image')),
  count int not null default 0,
  primary key (user_id, day, feature)
);
alter table public.feature_usage enable row level security;
revoke all on public.feature_usage from anon, authenticated;
drop policy if exists "no client access" on public.feature_usage;
create policy "no client access" on public.feature_usage as restrictive for all to anon, authenticated using (false) with check (false);

create table if not exists public.feature_global (
  day date not null,
  feature text not null,
  count int not null default 0,
  primary key (day, feature)
);
alter table public.feature_global enable row level security;
revoke all on public.feature_global from anon, authenticated;
drop policy if exists "no client access" on public.feature_global;
create policy "no client access" on public.feature_global as restrictive for all to anon, authenticated using (false) with check (false);

create or replace function public.bump_feature(p_user uuid, p_feature text)
returns table (user_count int, global_count int)
language plpgsql
security definer
set search_path = ''
as $$
declare d date := (now() at time zone 'utc')::date; u int; g int;
begin
  insert into public.feature_usage (user_id, day, feature, count) values (p_user, d, p_feature, 1)
  on conflict (user_id, day, feature) do update set count = public.feature_usage.count + 1
  returning count into u;
  insert into public.feature_global (day, feature, count) values (d, p_feature, 1)
  on conflict (day, feature) do update set count = public.feature_global.count + 1
  returning count into g;
  return query select u, g;
end $$;
revoke execute on function public.bump_feature(uuid, text) from public, anon, authenticated;

select cron.schedule('koresh-feature-cleanup', '47 3 * * *', $c$
  delete from public.feature_usage where day < (now() - interval '8 days')::date;
  delete from public.feature_global where day < (now() - interval '40 days')::date;
$c$);

-- ---------- Картинки: приватный бакет, папка = id юзера ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('images', 'images', false, 10485760, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = 10485760, allowed_mime_types = array['image/png', 'image/jpeg', 'image/webp'];

-- Читать (получить подписанную ссылку) можно только свои картинки; загружает только сервер
drop policy if exists "koresh images read own" on storage.objects;
create policy "koresh images read own" on storage.objects for select to authenticated
  using (bucket_id = 'images' and (storage.foldername(name))[1] = (select auth.uid())::text
         and coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);
