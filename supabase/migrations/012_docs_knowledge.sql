-- 0.5.8: настоящие документы через скиллы Claude (Word/Excel/PowerPoint/PDF) и общая база проверенных знаний.

-- ---------- Лимит на документы ----------
alter table public.feature_usage drop constraint if exists feature_usage_feature_check;
alter table public.feature_usage add constraint feature_usage_feature_check check (feature in ('search', 'image', 'doc'));

-- ---------- Готовые документы: приватный бакет, папка = id юзера. Пишет только сервер ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('outputs', 'outputs', false, 26214400, array[
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'application/pdf'
])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "koresh outputs read own" on storage.objects;
create policy "koresh outputs read own" on storage.objects for select to authenticated
  using (bucket_id = 'outputs' and (storage.foldername(name))[1] = (select auth.uid())::text
         and coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false);

-- ---------- Общая база знаний ----------
-- Только общие факты о мире, проверенные поиском в интернете (источник обязателен). Ничего личного.
-- Клиенту доступа нет вообще — читает и пишет только сервер.
create table if not exists public.world_facts (
  id bigint generated always as identity primary key,
  question text not null check (length(question) between 5 and 300),
  answer text not null check (length(answer) between 1 and 1000),
  source text not null check (source ~ '^https?://' and length(source) <= 500),
  qkey text generated always as (md5(lower(regexp_replace(question, '\s+', ' ', 'g')))) stored unique,
  fts tsvector generated always as (to_tsvector('russian', question || ' ' || answer)) stored,
  hits int not null default 0,
  created_by uuid references auth.users on delete set null,
  verified_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index if not exists world_facts_fts on public.world_facts using gin (fts);
alter table public.world_facts enable row level security;
revoke all on public.world_facts from anon, authenticated;
drop policy if exists "no client access" on public.world_facts;
create policy "no client access" on public.world_facts as restrictive for all to anon, authenticated using (false) with check (false);

-- Поиск похожих фактов по тексту вопроса (слова через ИЛИ, сортировка по релевантности)
create or replace function public.match_facts(q text, k int default 3)
returns table (id bigint, question text, answer text, source text, verified_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare words text;
begin
  select string_agg(quote_literal(w) || ':*', ' | ') into words
  from (select distinct w from regexp_split_to_table(lower(left(q, 500)), '[^[:alnum:]]+') w where length(w) >= 4 limit 20) s;
  if words is null then return; end if;
  return query
    select f.id, f.question, f.answer, f.source, f.verified_at
    from public.world_facts f
    where f.expires_at > now() and f.fts @@ to_tsquery('russian', words)
    order by ts_rank(f.fts, to_tsquery('russian', words)) desc
    limit least(k, 5);
end $$;
revoke execute on function public.match_facts(text, int) from public, anon, authenticated;

select cron.schedule('koresh-facts-cleanup', '13 4 * * *', $c$
  delete from public.world_facts where expires_at < now() - interval '30 days';
$c$);
