-- Счётчик озвучки: отдельно от сообщений. Строка с нулевым uuid — общий счётчик на весь сервис.
create table if not exists public.tts_usage (
  user_id uuid not null,
  day date not null default current_date,
  count int not null default 0,
  primary key (user_id, day)
);
alter table public.tts_usage enable row level security;
revoke all on public.tts_usage from anon, authenticated;
create policy "no client access" on public.tts_usage as restrictive for all to anon, authenticated using (false) with check (false);

create or replace function public.bump_tts(p_user uuid)
returns table (user_count int, global_count int)
language plpgsql
security definer
set search_path = ''
as $$
declare u int; g int;
begin
  insert into public.tts_usage (user_id, day, count) values (p_user, current_date, 1)
  on conflict (user_id, day) do update set count = public.tts_usage.count + 1 returning count into u;
  insert into public.tts_usage (user_id, day, count) values ('00000000-0000-0000-0000-000000000000', current_date, 1)
  on conflict (user_id, day) do update set count = public.tts_usage.count + 1 returning count into g;
  return query select u, g;
end $$;
revoke execute on function public.bump_tts(uuid) from public, anon, authenticated;

-- старые счётчики чистим вместе с остальными (раз в сутки)
select cron.schedule('koresh-tts-cleanup', '23 3 * * *', $c$ delete from public.tts_usage where day < current_date - 30; $c$);
