-- Только настоящие аккаунты: анонимные сессии не видят и не меняют данные
do $$
declare t text;
begin
  foreach t in array array['profiles','messages','conversations','usage','user_plugins','reports'] loop
    execute format('drop policy if exists "real accounts only" on public.%I', t);
    execute format($p$create policy "real accounts only" on public.%I as restrictive for all to authenticated
      using (coalesce((select (auth.jwt()->>'is_anonymous')::boolean), false) = false)
      with check (coalesce((select (auth.jwt()->>'is_anonymous')::boolean), false) = false)$p$, t);
  end loop;
end $$;
grant update (user_id, plugin, enabled) on public.user_plugins to authenticated;
