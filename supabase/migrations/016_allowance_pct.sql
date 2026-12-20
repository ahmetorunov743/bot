-- Остаток в процентах для юзера: порция и месяц + когда обновятся. Долларов наружу не отдаём.
drop function if exists public.my_allowance();
create function public.my_allowance()
returns table(level text, window_ends timestamptz, window_left_pct int, month_left_pct int, month_resets timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare cfg jsonb; pl text; budget numeric; share numeric; hrs numeric; s record; launch boolean;
  wcap numeric; wl int; ml int; mres timestamptz; wend timestamptz;
begin
  if auth.uid() is null then return; end if;
  select value into cfg from public.app_config where key = 'plans';
  select coalesce((select value = 'true'::jsonb from public.app_config where key = 'launch_mode'), false) into launch;
  select case
    when p.banned then 'free'
    when p.plan in ('plus','pro','business_director','business_member')
         and (p.plan_until is null or p.plan_until > now()) then p.plan
    when p.is_premium then 'pro'
    when launch then 'plus' else 'free' end
  into pl from public.profiles p where p.id = auth.uid();
  pl := coalesce(pl, 'free');
  budget := coalesce((cfg #>> array['plans', pl, 'budget_usd'])::numeric, 1);
  share := coalesce((cfg ->> 'window_share')::numeric, 0.1);
  hrs := coalesce((cfg ->> 'window_hours')::numeric, 4.5);
  select * into s from public.budget_status(auth.uid(), hrs);
  wcap := budget * share;
  ml := greatest(0, least(100, floor(100 * (1 - coalesce(s.month_spent, 0) / nullif(budget, 0)))))::int;
  wl := greatest(0, least(100, floor(100 * (1 - coalesce(s.window_spent, 0) / nullif(wcap, 0)))))::int;
  wl := least(wl, ml); -- порция не может быть больше остатка месяца
  wend := case when coalesce(s.window_spent, 0) > 0 then s.window_ends else null end;
  mres := (date_trunc('month', now() at time zone 'utc') + interval '1 month') at time zone 'utc';
  return query select
    case when ml <= 0 then 'out_month'
         when wl <= 0 then 'out_window'
         when ml <= 20 or wl <= 20 then 'low'
         else 'ok' end,
    wend, wl, ml, mres;
end $$;
revoke all on function public.my_allowance() from public, anon;
grant execute on function public.my_allowance() to authenticated;
