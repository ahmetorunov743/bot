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

// Плагин GitHub: status / start / finish / disconnect. Токен никогда не уходит клиенту.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const ALLOWED_ORIGINS = new Set(
  ["https://ahmetorunov743.github.io", ...(Deno.env.get("ALLOWED_ORIGINS") ?? "").split(",")]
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

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 4096) return json({ error: "too_big" }, 413);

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
    default:
      return json({ error: "action" }, 400);
  }
}));
