import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { type Account, checkLogin, EMAIL_RE, executeSend, loadAccount, PROVIDERS, sealPass, validHost } from "./mail.ts";

// Плагин «Почта»: status / connect / disconnect / confirm. Пароль никогда не уходит клиенту.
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

/** Плагины — с Pro и в Бизнесе */
async function isPro(userId: string): Promise<boolean> {
  const { data: p } = await admin.from("profiles").select("plan, plan_until, banned").eq("id", userId).maybeSingle();
  if (!p || p.banned) return false;
  const live = !p.plan_until || Date.parse(p.plan_until) > Date.now();
  return live && ["pro", "business_director", "business_member"].includes(p.plan);
}

// Защита от перебора паролей: не больше 5 попыток подключения за 10 минут
const tries = new Map<string, number[]>();
function tooMany(userId: string): boolean {
  const now = Date.now();
  const t = (tries.get(userId) ?? []).filter((x) => now - x < 600_000);
  t.push(now);
  tries.set(userId, t);
  return t.length > 5;
}

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 16_384) return json({ error: "too_big" }, 413);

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
      const { data: row } = await admin.from("email_accounts").select("email, provider, smtp_host").eq("user_id", userId).maybeSingle();
      const { data: p } = await admin.from("user_plugins").select("enabled").eq("user_id", userId).eq("plugin", "email").maybeSingle();
      return json({
        connected: Boolean(row),
        email: row?.email ?? null,
        provider: row?.provider ?? null,
        can_send: Boolean(row?.smtp_host),
        enabled: Boolean(row && p?.enabled),
      });
    }
    case "connect": {
      if (!(await isPro(userId))) return json({ error: "plan", reply: "Плагины доступны в Pro." }, 403);
      if (tooMany(userId)) return json({ error: "rate", reply: "Слишком много попыток. Подожди 10 минут." }, 429);
      const provider = typeof body.provider === "string" && (body.provider in PROVIDERS || body.provider === "custom") ? body.provider : null;
      const email = typeof body.email === "string" ? body.email.trim().toLowerCase().slice(0, 254) : "";
      const pass = typeof body.password === "string" ? (provider === "gmail" ? body.password.replace(/\s+/g, "") : body.password.trim()) : "";
      if (!provider || !EMAIL_RE.test(email) || !pass || pass.length > 200) return json({ error: "input", reply: "Проверь адрес и пароль." }, 400);
      let imap: string, smtp: string | null;
      if (provider === "custom") {
        imap = String(body.imap_host ?? "").trim().toLowerCase();
        smtp = String(body.smtp_host ?? "").trim().toLowerCase() || null;
        if (!validHost(imap) || (smtp && !validHost(smtp))) return json({ error: "host", reply: "Укажи адрес сервера, например imap.example.com" }, 400);
      } else {
        imap = PROVIDERS[provider].imap;
        smtp = PROVIDERS[provider].smtp;
      }
      const acc: Account = { email, imap_host: imap, smtp_host: smtp, username: email, pass };
      try {
        await checkLogin(acc);
      } catch (e) {
        return json({ error: "login", reply: String((e as Error).message).slice(0, 200) }, 400);
      }
      await admin.from("email_accounts").upsert({
        user_id: userId, email, provider, imap_host: imap, smtp_host: smtp, username: email, pass_enc: await sealPass(pass),
      });
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: "email", enabled: true, updated_at: new Date().toISOString() });
      return json({ connected: true, email, can_send: Boolean(smtp) });
    }
    case "disconnect": {
      await admin.from("email_accounts").delete().eq("user_id", userId);
      await admin.from("user_plugins").upsert({ user_id: userId, plugin: "email", enabled: false, updated_at: new Date().toISOString() });
      return json({ connected: false });
    }
    case "confirm": {
      const id = typeof body.id === "string" && UUID_RE.test(body.id) ? body.id : null;
      if (!id) return json({ error: "id" }, 400);
      const { data: row } = await admin.from("plugin_actions").select("id, plugin, kind, payload, status, created_at")
        .eq("id", id).eq("user_id", userId).maybeSingle();
      if (!row || row.plugin !== "email") return json({ error: "not_found" }, 404);
      if (row.status !== "pending") return json({ status: row.status });
      if (Date.now() - Date.parse(row.created_at) > 24 * 3600_000) {
        await admin.from("plugin_actions").update({ status: "expired", payload: {}, decided_at: new Date().toISOString() }).eq("id", id);
        return json({ status: "expired" });
      }
      // Захват записи атомарно: двойное «Да» не отправит письмо дважды
      const yes = body.yes === true;
      const { data: claimed } = await admin.from("plugin_actions")
        .update({ status: yes ? "done" : "rejected", decided_at: new Date().toISOString(), ...(yes ? {} : { payload: {} }) })
        .eq("id", id).eq("status", "pending").select("id");
      if (!claimed?.length) return json({ status: "done" });
      if (!yes) return json({ status: "rejected" });
      let status = "done", result: string;
      try {
        if (!(await isPro(userId))) throw new Error("Плагины доступны в Pro.");
        if (row.kind !== "send") throw new Error("неизвестное действие");
        const acc = await loadAccount(admin, userId);
        if (!acc) throw new Error("Почта не подключена или выключена");
        result = await executeSend(acc, row.payload);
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
