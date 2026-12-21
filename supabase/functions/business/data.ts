// Этап 4.4: где компания хранит данные о клиентах и сотрудниках — Google Диск или папка на компьютере.
// Папку держит вкладка Kimaro в Chrome у главного или генерального: вопросы приходят по Realtime,
// ответ вкладка отдаёт сюда (files_answer). Сам сервер содержимое папки не хранит — только ответ на вопрос, 2 дня.
// deno-lint-ignore-file no-explicit-any
import { readRules } from "./money.ts";
import type { Ctx } from "./work.ts";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (error: string, status = 400) => json({ error }, status);
async function must<T>(q: PromiseLike<{ data: T; error: any }>): Promise<T> {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}

export const HOST_FRESH_MS = 90_000; // вкладка шлёт «я на связи» раз в 30 с
const isHost = (role: string) => role === "owner" || role === "ceo";

export async function dataAction(ctx: Ctx): Promise<Response | null> {
  const { admin, me, b } = ctx;
  const company = ctx.company as any;
  switch (b.action) {
    case "data_get": {
      if (!isHost(me.role)) return fail("forbidden", 403);
      const c = await must(admin.from("companies").select("data_source, local_seen_at, rules").eq("id", company.id).single()) as any;
      return json({
        data_source: c.data_source,
        local_scope: readRules(c.rules).local_scope,
        host_online: Boolean(c.local_seen_at && Date.now() - Date.parse(c.local_seen_at) < HOST_FRESH_MS),
        can_edit: me.role === "owner",
      });
    }
    case "data_save": {
      if (me.role !== "owner") return fail("forbidden", 403);
      const ds = b.data_source === "local" ? "local" : b.data_source === "drive" ? "drive" : null;
      if (!ds) return fail("data_source");
      const rules = readRules({ ...readRules(company.rules), local_scope: b.local_scope === "all" ? "all" : "leads" });
      await must(admin.from("companies").update({ data_source: ds, rules }).eq("id", company.id));
      return json({ ok: true });
    }
    // Вкладка с папкой: «я на связи»
    case "files_ping": {
      if (!isHost(me.role)) return fail("forbidden", 403);
      await must(admin.from("companies").update({ local_seen_at: new Date().toISOString() }).eq("id", company.id).eq("data_source", "local"));
      return json({ ok: true });
    }
    // Вкладка с папкой: ответ на вопрос бота
    case "files_answer": {
      if (!isHost(me.role)) return fail("forbidden", 403);
      const id = typeof b.id === "string" && UUID_RE.test(b.id) ? b.id : null;
      if (!id || typeof b.text !== "string") return fail("args");
      const since = new Date(Date.now() - 60_000).toISOString();
      await must(admin.from("biz_file_queries").update({ answer: b.text.slice(0, 12000), answered_at: new Date().toISOString() })
        .eq("id", id).eq("company_id", company.id).is("answered_at", null).gte("created_at", since));
      return json({ ok: true });
    }
  }
  return null;
}
