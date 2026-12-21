import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { authorizeUrl, configured, exchangeCode, getToken, isProvider, makeState, readState, saveTokens, SITE_URL, whoAmI } from "./oauthkit.ts";
import { executeSpotify } from "./apis.ts";

// Плагины Figma и Spotify: вход (OAuth), статус, отключение, подтверждение изменений плейлистов.
// verify_jwt выключен только ради возврата из Figma/Spotify (GET с подписанным state); POST проверяет вход сам.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const APP_RETURN = "com.orvena.kimaro://plugin-callback";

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

async function isPro(userId: string): Promise<boolean> {
  const { data: p } = await admin.from("profiles").select("plan, plan_until, banned").eq("id", userId).maybeSingle();
  if (!p || p.banned) return false;
  const live = !p.plan_until || Date.parse(p.plan_until) > Date.now();
  return live && ["pro", "business_director", "business_member"].includes(p.plan);
}

function back(app: boolean, provider: string, ok: boolean): Response {
  const q = `${provider}=${ok ? "ok" : "fail"}`;
  return new Response(null, {
    status: 302,
    headers: { Location: app ? `${APP_RETURN}?${q}` : `${SITE_URL}?${q}`, "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });
}

async function callback(url: URL): Promise<Response> {
  const st = await readState(url.searchParams.get("state") ?? "");
  if (!st) return back(false, "plugin", false);
  const app = st.a === 1;
  const code = url.searchParams.get("code") ?? "";
  if (!configured(st.p) || !/^[\w\-./~]{10,600}$/.test(code)) return back(app, st.p, false);
  const t = await exchangeCode(st.p, code);
  if (!t.access_token) {
    console.error(`${st.p} exchange failed`, t.error);
    return back(app, st.p, false);
  }
  await saveTokens(admin, st.u, st.p, t, await whoAmI(st.p, t.access_token));
  await admin.from("user_plugins").upsert({ user_id: st.u, plugin: st.p, enabled: true, updated_at: new Date().toISOString() });
  return back(app, st.p, true);
}

Deno.serve(withCors(async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET") {
    if (url.searchParams.has("state")) return await callback(url);
    return json({ error: "method" }, 405);
  }
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 8192) return json({ error: "too_big" }, 413);

  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const userId = auth.user.id;

  // deno-lint-ignore no-explicit-any
  let body: any = {};
  try {
    body = await req.json();
  } catch { /* пусто */ }

  if (body.action === "confirm") {
    const id = typeof body.id === "string" && UUID_RE.test(body.id) ? body.id : null;
    if (!id) return json({ error: "id" }, 400);
    const { data: row } = await admin.from("plugin_actions").select("id, plugin, kind, payload, status, created_at")
      .eq("id", id).eq("user_id", userId).maybeSingle();
    if (!row || row.plugin !== "spotify") return json({ error: "not_found" }, 404);
    if (row.status !== "pending") return json({ status: row.status });
    if (Date.now() - Date.parse(row.created_at) > 24 * 3600_000) {
      await admin.from("plugin_actions").update({ status: "expired", payload: {}, decided_at: new Date().toISOString() }).eq("id", id);
      return json({ status: "expired" });
    }
    const yes = body.yes === true;
    const { data: claimed } = await admin.from("plugin_actions")
      .update({ status: yes ? "done" : "rejected", decided_at: new Date().toISOString(), ...(yes ? {} : { payload: {} }) })
      .eq("id", id).eq("status", "pending").select("id");
    if (!claimed?.length) return json({ status: "done" });
    if (!yes) return json({ status: "rejected" });
    let status = "done", result: string;
    try {
      if (!(await isPro(userId))) throw new Error("Плагины доступны в Pro.");
      const token = await getToken(admin, userId, "spotify");
      if (!token) throw new Error("Spotify не подключён или выключен");
      result = await executeSpotify(token, row.kind, row.payload);
    } catch (e) {
      status = "failed";
      result = (e as Error).message.slice(0, 300);
    }
    await admin.from("plugin_actions").update({ status, result, payload: {} }).eq("id", id);
    return json({ status, result });
  }

  const p = body.plugin;
  if (!isProvider(p)) return json({ error: "plugin" }, 400);
  switch (body.action) {
    case "status": {
      const { data: row } = await admin.from("plugin_tokens").select("account").eq("user_id", userId).eq("provider", p).maybeSingle();
      const { data: e } = await admin.from("user_plugins").select("enabled").eq("user_id", userId).eq("plugin", p).maybeSingle();
      return json({ configured: configured(p), connected: Boolean(row), account: row?.account ?? null, enabled: Boolean(row && e?.enabled) });
    }
    case "start": {
      if (!configured(p)) return json({ error: "config", reply: "Этот плагин ещё не настроен на сервере." }, 503);
      if (!(await isPro(userId))) return json({ error: "plan", reply: "Плагины доступны в Pro." }, 403);
      return json({ url: authorizeUrl(p, await makeState(userId, p, body.platform === "app")) });
    }
    case "disconnect": {
      await admin.from("plugin_tokens").delete().eq("user_id", userId).eq("provider", p);
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: p, enabled: false, updated_at: new Date().toISOString() });
      return json({ connected: false });
    }
    default:
      return json({ error: "action" }, 400);
  }
}));
