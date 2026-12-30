import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { config, effectivePlan, launchMode } from "./plans.ts";

// Админка Кореша: жалобы, техподдержка, статистика, подписки и бан.
// Пускает ТОЛЬКО тех, кто есть в таблице public.admins (проверка на сервере при каждом запросе).

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CATEGORIES = ["rude", "wrong", "dangerous", "misunderstood", "voice", "bug", "payment", "idea", "support", "other"];

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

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

async function emailOf(id: string): Promise<string | null> {
  const { data } = await admin.auth.admin.getUserById(id);
  return data?.user?.email ?? null;
}

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 8_000) return json({ error: "too_big" }, 413);
  const token = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error: authErr } = await admin.auth.getUser(token);
  if (authErr || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const me = auth.user.id;
  const { data: isAdmin } = await admin.from("admins").select("user_id").eq("user_id", me).maybeSingle();
  if (!isAdmin) {
    console.warn("admin: denied", me);
    return json({ error: "forbidden" }, 403);
  }

  // deno-lint-ignore no-explicit-any
  let b: any = {};
  try {
    b = await req.json();
  } catch { /* пусто */ }
  const action = String(b.action ?? "");

  if (action === "me") {
    const { data: p } = await admin.from("profiles").select("plan").eq("id", me).maybeSingle();
    return json({ ok: true, plan: p?.plan ?? "free" });
  }

  // Тестовый тариф для себя: админ переключает свой тариф, чтобы проверить приложение глазами любого клиента
  if (action === "set_my_plan") {
    const plan = ["free", "plus", "pro", "business_director", "business_member"].includes(b.plan) ? b.plan : null;
    if (!plan) return json({ error: "bad" }, 400);
    const { error } = await admin.from("profiles")
      .update({ plan, plan_until: null, plan_source: "manual", is_premium: false }).eq("id", me);
    console.log("admin: set_my_plan", me, plan);
    return error ? json({ error: "db" }, 500) : json({ ok: true, plan });
  }

  if (action === "stats") {
    const since30 = new Date(Date.now() - 30 * 86400_000).toISOString();
    const since7 = new Date(Date.now() - 7 * 86400_000).toISOString();
    const today = new Date().toISOString().slice(0, 10);
    const [users, users7, plus, pro, banned, newReports, globalToday, recent] = await Promise.all([
      admin.from("profiles").select("id", { count: "exact", head: true }),
      admin.from("profiles").select("id", { count: "exact", head: true }).gt("created_at", since7),
      admin.from("profiles").select("id", { count: "exact", head: true }).eq("plan", "plus"),
      admin.from("profiles").select("id", { count: "exact", head: true }).eq("plan", "pro"),
      admin.from("profiles").select("id", { count: "exact", head: true }).eq("banned", true),
      admin.from("reports").select("id", { count: "exact", head: true }).eq("status", "new"),
      admin.from("global_usage").select("count").eq("day", today).maybeSingle(),
      admin.from("reports").select("category").gt("created_at", since30).limit(5000),
    ]);
    const { data: feat } = await admin.from("feature_global").select("feature, count").eq("day", today);
    const { data: costs } = await admin.rpc("cost_summary");
    const has = (k: string) => Boolean(Deno.env.get(k));
    const byCategory: Record<string, number> = {};
    for (const r of recent.data ?? []) {
      const c = r.category ?? "other";
      byCategory[c] = (byCategory[c] ?? 0) + 1;
    }
    return json({
      users: users.count ?? 0,
      users_7d: users7.count ?? 0,
      plus: plus.count ?? 0,
      pro: pro.count ?? 0,
      banned: banned.count ?? 0,
      reports_new: newReports.count ?? 0,
      messages_today: globalToday.data?.count ?? 0,
      reports_30d_by_category: byCategory,
      searches_today: feat?.find((f) => f.feature === "search")?.count ?? 0,
      images_today: feat?.find((f) => f.feature === "image")?.count ?? 0,
      launch_mode: await launchMode(admin),
      costs_month: costs ?? [],
      // Какие ключи вставлены (только да/нет — сами ключи никогда не отдаём)
      services: {
        claude: has("ANTHROPIC_API_KEY"), groq: has("GROQ_API_KEY"), gemini: has("GEMINI_API_KEY"),
        elevenlabs: has("ELEVENLABS_API_KEY"), tavily: has("TAVILY_API_KEY"),
        google_play: has("GOOGLE_PLAY_SERVICE_ACCOUNT"), stripe: has("STRIPE_SECRET_KEY"),
        stripe_webhook: has("STRIPE_WEBHOOK_SECRET"),
      },
    });
  }

  if (action === "reports") {
    const status = ["new", "seen", "resolved"].includes(b.status) ? b.status : "new";
    let q = admin.from("reports").select("id, user_id, message_id, reason, category, comment, status, admin_note, created_at")
      .eq("status", status).order("created_at", { ascending: false }).limit(50);
    if (CATEGORIES.includes(b.category)) q = q.eq("category", b.category);
    const { data: reports, error } = await q;
    if (error) return json({ error: "db" }, 500);
    // К каждой жалобе — ответ кореша и сообщение юзера перед ним (контекст)
    const ids = (reports ?? []).map((r) => r.message_id).filter(Boolean);
    const { data: msgs } = ids.length
      ? await admin.from("messages").select("id, conversation_id, content, created_at").in("id", ids)
      : { data: [] };
    const byId = new Map((msgs ?? []).map((m) => [m.id, m]));
    const emails = new Map<string, string | null>();
    for (const r of reports ?? []) if (!emails.has(r.user_id)) emails.set(r.user_id, await emailOf(r.user_id));
    const out = [];
    for (const r of reports ?? []) {
      const m = r.message_id ? byId.get(r.message_id) : null;
      let before: string | null = null;
      if (m?.conversation_id) {
        const { data: prev } = await admin.from("messages").select("content").eq("conversation_id", m.conversation_id)
          .eq("role", "user").lt("created_at", m.created_at).order("created_at", { ascending: false }).limit(1).maybeSingle();
        before = prev?.content?.slice(0, 2000) ?? null;
      }
      out.push({ ...r, email: emails.get(r.user_id), bot_message: m?.content?.slice(0, 4000) ?? null, user_message: before });
    }
    return json({ reports: out });
  }

  if (action === "report_status") {
    const id = Number(b.id);
    if (!Number.isInteger(id) || !["new", "seen", "resolved"].includes(b.status)) return json({ error: "bad" }, 400);
    const { error } = await admin.from("reports").update({
      status: b.status,
      resolved_at: b.status === "resolved" ? new Date().toISOString() : null,
      admin_note: typeof b.note === "string" ? b.note.slice(0, 1000) : undefined,
    }).eq("id", id);
    console.log("admin: report_status", me, id, b.status);
    return error ? json({ error: "db" }, 500) : json({ ok: true });
  }

  if (action === "find_user") {
    let id = typeof b.query === "string" && UUID_RE.test(b.query.trim()) ? b.query.trim() : null;
    if (!id && typeof b.query === "string" && b.query.includes("@") && b.query.length < 200) {
      const { data } = await admin.rpc("admin_find_user", { p_email: b.query });
      id = data?.[0]?.id ?? null;
    }
    if (!id) return json({ error: "not_found" }, 404);
    const { data: p } = await admin.from("profiles").select("id, name, plan, plan_until, banned, is_premium, created_at").eq("id", id).maybeSingle();
    if (!p) return json({ error: "not_found" }, 404);
    const plan = await effectivePlan(admin, p);
    // deno-lint-ignore no-explicit-any
    const { data: bs } = await admin.rpc("budget_status", { p_user: id, p_window_hours: config().window_hours }).single() as { data: any };
    const used = Number(bs?.month_spent ?? 0);
    const { count: reports } = await admin.from("reports").select("id", { count: "exact", head: true }).eq("user_id", id);
    return json({ user: { ...p, email: await emailOf(id), effective_plan: plan, month_used_usd: used, month_budget_usd: config().plans[plan]?.budget_usd ?? 0, images_month: Number(bs?.images ?? 0), reports: reports ?? 0 } });
  }

  // Режим запуска: пока включён, у всех минимум Plus и оплата в приложении спрятана
  if (action === "set_launch") {
    const on = b.on === true;
    const { error } = await admin.from("app_config")
      .upsert({ key: "launch_mode", value: on, updated_at: new Date().toISOString() });
    console.log("admin: set_launch", me, on);
    return error ? json({ error: "db" }, 500) : json({ ok: true, launch_mode: on });
  }

  if (action === "set_plan") {
    const id = typeof b.user_id === "string" && UUID_RE.test(b.user_id) ? b.user_id : null;
    const plan = ["free", "plus", "pro", "business_director", "business_member"].includes(b.plan) ? b.plan : null;
    const days = Number(b.days);
    if (!id || !plan || (plan !== "free" && (!Number.isInteger(days) || days < 1 || days > 400))) return json({ error: "bad" }, 400);
    const until = plan === "free" ? null : new Date(Date.now() + days * 86400_000).toISOString();
    const { error } = await admin.from("profiles").update({ plan, plan_until: until, plan_source: "manual" }).eq("id", id);
    console.log("admin: set_plan", me, id, plan, days);
    return error ? json({ error: "db" }, 500) : json({ ok: true, plan_until: until });
  }

  if (action === "ban") {
    const id = typeof b.user_id === "string" && UUID_RE.test(b.user_id) ? b.user_id : null;
    if (!id || id === me) return json({ error: "bad" }, 400);
    const { error } = await admin.from("profiles").update({ banned: b.banned === true }).eq("id", id);
    console.log("admin: ban", me, id, b.banned === true);
    return error ? json({ error: "db" }, 500) : json({ ok: true });
  }

  return json({ error: "action" }, 400);
}));
