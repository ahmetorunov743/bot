-- Клиенту не нужно менять id профиля (RLS и так не даёт сменить на чужой) — убираем лишнее право
revoke update (id) on public.profiles from authenticated;
-- Функция проверки realtime-канала: пустой search_path, все имена полностью
create or replace function public.biz_can_host(p_topic text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.company_members m
    where m.user_id = (select auth.uid()) and m.status = 'active' and m.role in ('owner', 'ceo')
      and p_topic = 'bizfiles:' || m.company_id::text
  );
$$;
revoke execute on function public.biz_can_host(text) from public, anon;
grant execute on function public.biz_can_host(text) to authenticated;
