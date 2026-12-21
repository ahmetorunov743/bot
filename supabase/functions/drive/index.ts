import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import {
  authorizeUrl,
  DRIVE_CONFIGURED,
  exchangeCode,
  executeCreate,
  getDriveToken,
  fileMeta,
  makeTicket,
  PICKER_APP_ID,
  PICKER_KEY,
  readTicket,
  revoke,
  saveTokens,
  SITE_URL,
} from "./gdrive.ts";

// Плагин «Google Диск». verify_jwt выключен только ради возврата из Google (GET) и окна выбора файлов
// (подписанный билет); все остальные действия проверяют вход пользователя сами.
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

/** Возврат: на сайт или в приложение Android (по метке в state) */
function back(app: boolean, ok: boolean): Response {
  const target = app ? `${APP_RETURN}?drive=${ok ? "ok" : "fail"}` : `${SITE_URL}?drive=${ok ? "ok" : "fail"}`;
  return new Response(null, { status: 302, headers: { Location: target, "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
}

async function callback(url: URL): Promise<Response> {
  const st = await readTicket(url.searchParams.get("state") ?? "", "state");
  const app = st?.p === "app";
  const code = url.searchParams.get("code") ?? "";
  if (!st || !DRIVE_CONFIGURED || !/^[\w\-./]{10,300}$/.test(code)) return back(app, false);
  const t = await exchangeCode(code);
  if (!t.access_token) {
    console.error("drive exchange failed", t.error);
    return back(app, false);
  }
  await saveTokens(admin, st.u, t);
  await admin.from("user_plugins").upsert({ user_id: st.u, plugin: "drive", enabled: true, updated_at: new Date().toISOString() });
  return back(app, true);
}

Deno.serve(withCors(async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET") {
    if (url.searchParams.has("state")) return await callback(url);
    return json({ error: "method" }, 405);
  }
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 8192) return json({ error: "too_big" }, 413);

  // deno-lint-ignore no-explicit-any
  let body: any = {};
  try {
    body = await req.json();
  } catch { /* пусто */ }

  // Окно выбора файлов (drive.html): по подписанному билету отдаём короткий токен drive.file самого пользователя
  if (body.action === "picker") {
    const t = await readTicket(String(body.ticket ?? ""), "pick");
    if (!t) return json({ error: "ticket", reply: "Ссылка устарела. Открой выбор файлов из Kimaro ещё раз." }, 401);
    if (!(await isPro(t.u))) return json({ error: "plan" }, 403);
    const token = await getDriveToken(admin, t.u, false);
    if (!token) return json({ error: "not_connected", reply: "Сначала подключи Google Диск в Kimaro." }, 409);
    return json({ token, api_key: PICKER_KEY, app_id: PICKER_APP_ID, client_id: Deno.env.get("GOOGLE_CLIENT_ID") ?? "", company: Boolean(t.c) });
  }

  // Главный выбрал файлы компании в окне Google: сохраняем в список компании
  if (body.action === "picked") {
    const t = await readTicket(String(body.ticket ?? ""), "pick");
    if (!t || !t.c) return json({ error: "ticket" }, 401);
    const { data: co } = await admin.from("companies").select("id, drive_files").eq("id", t.c).eq("owner_id", t.u).maybeSingle();
    if (!co) return json({ error: "forbidden" }, 403);
    const token = await getDriveToken(admin, t.u, false);
    if (!token) return json({ error: "not_connected" }, 409);
    const list: any[] = Array.isArray(co.drive_files) ? co.drive_files : [];
    const ids = (Array.isArray(body.ids) ? body.ids : []).map(String).slice(0, 50);
    let added = 0;
    for (const id of ids) {
      if (list.length >= 200 || list.some((f) => f.id === id)) continue;
      const m = await fileMeta(token, id);
      if (m && m.mime !== "application/vnd.google-apps.folder") {
        list.push(m);
        added++;
      }
    }
    await admin.from("companies").update({ drive_files: list }).eq("id", co.id);
    return json({ added, total: list.length });
  }

  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const userId = auth.user.id;

  switch (body.action) {
    case "status": {
      const { data: row } = await admin.from("drive_tokens").select("google_email").eq("user_id", userId).maybeSingle();
      const { data: p } = await admin.from("user_plugins").select("enabled").eq("user_id", userId).eq("plugin", "drive").maybeSingle();
      return json({ configured: DRIVE_CONFIGURED && Boolean(PICKER_KEY), connected: Boolean(row), email: row?.google_email ?? null, enabled: Boolean(row && p?.enabled) });
    }
    case "start": {
      if (!DRIVE_CONFIGURED) return json({ error: "config", reply: "Google Диск ещё не настроен на сервере." }, 503);
      if (!(await isPro(userId))) return json({ error: "plan", reply: "Плагины доступны в Pro." }, 403);
      return json({ url: authorizeUrl(await makeTicket(userId, "state", { p: body.platform === "app" ? "app" : "web" })) });
    }
    case "pick_link": {
      if (!(await isPro(userId))) return json({ error: "plan", reply: "Плагины доступны в Pro." }, 403);
      let extra: Record<string, unknown> = {};
      if (body.company === true) {
        const { data: co } = await admin.from("companies").select("id").eq("owner_id", userId).maybeSingle();
        if (!co) return json({ error: "forbidden", reply: "Файлы компании выбирает только главный." }, 403);
        extra = { c: co.id };
      }
      return json({ url: `${SITE_URL}drive.html#t=${await makeTicket(userId, "pick", extra, 15)}` });
    }
    case "company_files": {
      const { data: co } = await admin.from("companies").select("drive_files").eq("owner_id", userId).maybeSingle();
      if (!co) return json({ error: "forbidden" }, 403);
      return json({ files: co.drive_files ?? [] });
    }
    case "company_remove": {
      const { data: co } = await admin.from("companies").select("id, drive_files").eq("owner_id", userId).maybeSingle();
      if (!co) return json({ error: "forbidden" }, 403);
      const list = ((co.drive_files ?? []) as any[]).filter((f) => f.id !== String(body.id ?? ""));
      await admin.from("companies").update({ drive_files: list }).eq("id", co.id);
      return json({ files: list });
    }
    case "disconnect": {
      await revoke(admin, userId);
      await admin.from("drive_tokens").delete().eq("user_id", userId);
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: "drive", enabled: false, updated_at: new Date().toISOString() });
      return json({ connected: false });
    }
    case "confirm": {
      const id = typeof body.id === "string" && UUID_RE.test(body.id) ? body.id : null;
      if (!id) return json({ error: "id" }, 400);
      const { data: row } = await admin.from("plugin_actions").select("id, plugin, kind, payload, status, created_at")
        .eq("id", id).eq("user_id", userId).maybeSingle();
      if (!row || row.plugin !== "drive") return json({ error: "not_found" }, 404);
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
        if (row.kind !== "create") throw new Error("неизвестное действие");
        const token = await getDriveToken(admin, userId);
        if (!token) throw new Error("Google Диск не подключён или выключен");
        result = await executeCreate(token, row.payload);
      } catch (e) {
        status = "failed";
        result = (e as Error).message.slice(0, 300);
      }
      await admin.from("plugin_actions").update({ status, result, payload: {} }).eq("id", id);
      return json({ status, result });
    }
    default:
      return json({ error: "action" }, 400);
  }
}));
