import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  authorizeUrl,
  checkState,
  exchangeCode,
  GH_CONFIGURED,
  getUserToken,
  ghLogin,
  makeState,
  revokeToken,
  saveToken,
} from "./github.ts";
import { execute, importRepo, listRepos, stage } from "./write.ts";

// Плагин GitHub: status / start / finish / disconnect. Токен никогда не уходит клиенту.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const ALLOWED_ORIGINS = new Set(
  ["https://kimaro.io", "https://www.kimaro.io", "https://ahmetorunov743.github.io", ...(Deno.env.get("ALLOWED_ORIGINS") ?? "").split(",")]
    .map((s) => s.trim()).filter(Boolean),
);
function withCors(handler: (req: Request) => Promise<Response>) {
  return async (req: Request): Promise<Response> => {
    const origin = req.headers.get("Origin");
    const cors: Record<string, string> = {};
    if (origin && ALLOWED_ORIGINS.has(origin)) {
      cors["Access-Control-Allow-Origin"] = origin;
      cors["Access-Control-Allow-Headers"] = "authorization, x-client-info, apikey, content-type";
      cors["Access-Control-Allow-Methods"] = "POST, OPTIONS";
      cors["Access-Control-Max-Age"] = "86400";
      cors["Vary"] = "Origin";
    }
    if (req.method === "OPTIONS") {
      return new Response(null, { status: origin && cors["Access-Control-Allow-Origin"] ? 204 : 403, headers: cors });
    }
    const res = await handler(req);
    for (const [k, v] of Object.entries(cors)) res.headers.set(k, v);
    return res;
  };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** Плагины — с Pro и в Бизнесе (Plus из режима запуска сюда не попадает) */
async function isPro(userId: string): Promise<boolean> {
  const { data: p } = await admin.from("profiles").select("plan, plan_until, banned").eq("id", userId).maybeSingle();
  if (!p || p.banned) return false;
  const live = !p.plan_until || Date.parse(p.plan_until) > Date.now();
  return live && ["pro", "business_director", "business_member"].includes(p.plan);
}

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  // propose из Kimaro Кода везёт файлы проекта
  if (Number(req.headers.get("content-length") ?? 0) > 2_000_000) return json({ error: "too_big" }, 413);

  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const userId = auth.user.id;

  // deno-lint-ignore no-explicit-any
  let body: any = {};
  try {
    body = await req.json();
  } catch { /* пусто */ }

  switch (body.action) {
    case "status": {
      const { data: row } = await admin.from("github_tokens").select("login").eq("user_id", userId).maybeSingle();
      const { data: p } = await admin.from("user_plugins").select("enabled").eq("user_id", userId).eq("plugin", "github").maybeSingle();
      return json({ configured: GH_CONFIGURED, connected: Boolean(row), login: row?.login ?? null, enabled: Boolean(row && p?.enabled) });
    }
    case "start": {
      if (!GH_CONFIGURED) return json({ error: "config", reply: "Плагин GitHub ещё не настроен на сервере." }, 503);
      return json({ url: authorizeUrl(await makeState(userId)) });
    }
    case "finish": {
      if (!GH_CONFIGURED) return json({ error: "config" }, 503);
      const code = typeof body.code === "string" && /^[\w-]{4,100}$/.test(body.code) ? body.code : null;
      const state = typeof body.state === "string" ? body.state : "";
      if (!code || !(await checkState(state, userId))) {
        return json({ error: "state", reply: "Ссылка устарела или не твоя. Подключи GitHub заново." }, 400);
      }
      const t = await exchangeCode(code);
      if (!t.access_token) {
        console.error("github exchange failed", t.error);
        return json({ error: "exchange", reply: "GitHub не дал доступ. Попробуй ещё раз." }, 502);
      }
      const login = await ghLogin(t.access_token);
      await saveToken(admin, userId, t, login);
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: "github", enabled: true, updated_at: new Date().toISOString() });
      return json({ connected: true, login });
    }
    case "disconnect": {
      const token = await getUserToken(admin, userId, false);
      if (token) await revokeToken(token);
      await admin.from("github_tokens").delete().eq("user_id", userId);
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: "github", enabled: false, updated_at: new Date().toISOString() });
      return json({ connected: false });
    }
    // ---------- Этап 6.1: подтверждение действий и Kimaro Код ----------
    case "confirm": {
      const id = typeof body.id === "string" && UUID_RE.test(body.id) ? body.id : null;
      if (!id) return json({ error: "id" }, 400);
      const { data: row } = await admin.from("plugin_actions").select("id, plugin, kind, payload, status, created_at")
        .eq("id", id).eq("user_id", userId).maybeSingle();
      if (!row || row.plugin !== "github") return json({ error: "not_found" }, 404);
      if (row.status !== "pending") return json({ status: row.status });
      if (Date.now() - Date.parse(row.created_at) > 24 * 3600_000) {
        await admin.from("plugin_actions").update({ status: "expired", payload: {}, decided_at: new Date().toISOString() }).eq("id", id);
        return json({ status: "expired" });
      }
      // Захватываем запись атомарно: двойное нажатие «Да» не выполнит действие дважды
      const next = body.yes === true ? "running" : "rejected";
      const { data: claimed } = await admin.from("plugin_actions")
        .update({ status: next === "running" ? "done" : "rejected", decided_at: new Date().toISOString(), ...(next === "rejected" ? { payload: {} } : {}) })
        .eq("id", id).eq("status", "pending").select("id");
      if (!claimed?.length) return json({ status: "done" });
      if (next === "rejected") return json({ status: "rejected" });
      if (!(await isPro(userId))) {
        await admin.from("plugin_actions").update({ status: "failed", result: "Нужен тариф Pro", payload: {} }).eq("id", id);
        return json({ status: "failed", result: "Плагины доступны в Pro." });
      }
      const token = await getUserToken(admin, userId);
      let status = "done", result: string;
      try {
        if (!token) throw new Error("GitHub не подключён");
        result = await execute(token, row.kind, row.payload);
      } catch (e) {
        status = "failed";
        result = (e as Error).message.slice(0, 300);
      }
      await admin.from("plugin_actions").update({ status, result, payload: {} }).eq("id", id);
      return json({ status, result });
    }
    case "repos":
    case "import":
    case "propose": {
      if (!(await isPro(userId))) return json({ error: "plan", reply: "Плагины доступны в Pro." }, 403);
      const token = await getUserToken(admin, userId);
      if (!token) return json({ error: "not_connected", reply: "Сначала подключи GitHub в плагинах." }, 409);
      try {
        if (body.action === "repos") return json({ repos: await listRepos(token) });
        if (body.action === "import") return json(await importRepo(token, String(body.repo ?? ""), typeof body.ref === "string" ? body.ref : undefined));
        const st = stage("propose_changes", body);
        const { data: a } = await admin.from("plugin_actions")
          .insert({ user_id: userId, plugin: "github", kind: st.kind, summary: st.summary, payload: st.payload }).select("id").single();
        return json({ id: a!.id, summary: st.summary });
      } catch (e) {
        return json({ error: "github", reply: (e as Error).message.slice(0, 300) }, 400);
      }
    }
    default:
      return json({ error: "action" }, 400);
  }
}));
