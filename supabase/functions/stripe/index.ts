import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { applyPlan } from "./play.ts";

// Тариф Бизнес — только на сайте, через Stripe. Одна подписка у главного:
// места директоров ($30) и исполнителей ($15) — две позиции с количеством.
// Секреты: STRIPE_SECRET_KEY (sk_...), STRIPE_WEBHOOK_SECRET (whsec_...). Ключи только на сервере.
// Цены создаются в Stripe сами при первой покупке (по lookup_key), годовая — со скидкой 20%.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const KEY = Deno.env.get("STRIPE_SECRET_KEY") ?? "";
const WH_SECRET = Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "";
const SITE = (Deno.env.get("SITE_URL") ?? "https://kimaro.io/").replace(/\/?$/, "/");

const cents = (name: string, def: number) => {
  const v = Number(Deno.env.get(name) ?? "");
  return Number.isInteger(v) && v > 0 ? v : def;
};
// Цена места в месяц (в центах). Годовая = 12 мес. со скидкой 20%.
const SEAT = { director: cents("BIZ_DIRECTOR_CENTS", 3000), member: cents("BIZ_MEMBER_CENTS", 1500) };
const YEAR_DISCOUNT = 0.2;
type Seat = keyof typeof SEAT;
type Interval = "month" | "year";
const lookupKey = (seat: Seat, iv: Interval) => `kimaro_biz_${seat}_${iv}_v1`;
const MAX_SEATS = 500;
const LIVE = new Set(["active", "trialing", "past_due"]); // past_due — Stripe ещё пробует списать
const GRACE_MS = 3 * 86400_000;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const ALLOWED_ORIGINS = new Set(
  ["https://kimaro.io", "https://www.kimaro.io", "https://ahmetorunov743.github.io", ...(Deno.env.get("ALLOWED_ORIGINS") ?? "").split(",")]
    .map((s) => s.trim()).filter(Boolean),
);
function cors(req: Request): Record<string, string> {
  const origin = req.headers.get("Origin");
  if (!origin || !ALLOWED_ORIGINS.has(origin)) return {};
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "86400",
    "Vary": "Origin",
  };
}

// ---------- Stripe API ----------
function form(obj: Record<string, unknown>, prefix = "", out = new URLSearchParams()): URLSearchParams {
  for (const [k, v] of Object.entries(obj)) {
    if (v === undefined || v === null) continue;
    const key = prefix ? `${prefix}[${k}]` : k;
    if (Array.isArray(v)) v.forEach((item, i) => typeof item === "object" ? form(item as Record<string, unknown>, `${key}[${i}]`, out) : out.append(`${key}[${i}]`, String(item)));
    else if (typeof v === "object") form(v as Record<string, unknown>, key, out);
    else out.append(key, String(v));
  }
  return out;
}

// deno-lint-ignore no-explicit-any
async function stripe(method: "GET" | "POST" | "DELETE", path: string, params?: Record<string, unknown>, idem?: string): Promise<any> {
  const qs = params ? form(params).toString() : "";
  const res = await fetch(`https://api.stripe.com/v1/${path}${method === "GET" && qs ? `?${qs}` : ""}`, {
    method,
    headers: {
      Authorization: `Bearer ${KEY}`,
      ...(method === "POST" ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
      ...(idem ? { "Idempotency-Key": idem } : {}),
    },
    body: method === "POST" ? qs : undefined,
    signal: AbortSignal.timeout(20_000),
  });
  const d = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`stripe ${res.status} ${d?.error?.code ?? ""} ${String(d?.error?.message ?? "").slice(0, 160)}`);
  return d;
}

/** id цен по lookup_key; недостающие создаёт (один продукт «Kimaro Business»). */
async function prices(iv: Interval): Promise<Record<Seat, string>> {
  const keys = (["director", "member"] as Seat[]).map((s) => lookupKey(s, iv));
  const found = await stripe("GET", "prices", { lookup_keys: keys, active: true, limit: 10 });
  const out: Partial<Record<Seat, string>> = {};
  // deno-lint-ignore no-explicit-any
  for (const p of found.data ?? []) for (const s of ["director", "member"] as Seat[]) if (p.lookup_key === lookupKey(s, iv)) out[s] = p.id as string;
  for (const s of ["director", "member"] as Seat[]) {
    if (out[s]) continue;
    const amount = iv === "month" ? SEAT[s] : Math.round(SEAT[s] * 12 * (1 - YEAR_DISCOUNT));
    const p = await stripe("POST", "prices", {
      currency: "usd",
      unit_amount: amount,
      recurring: { interval: iv },
      lookup_key: lookupKey(s, iv),
      nickname: `Kimaro Business — ${s === "director" ? "Director" : "Member"} seat (${iv})`,
      product_data: { name: s === "director" ? "Kimaro Business — Director seat" : "Kimaro Business — Member seat" },
      metadata: { seat: s, interval: iv },
    }, `price-${lookupKey(s, iv)}`);
    out[s] = p.id;
  }
  return out as Record<Seat, string>;
}

async function customerFor(uid: string, email: string | undefined): Promise<string> {
  const { data } = await admin.from("stripe_customers").select("customer_id").eq("user_id", uid).maybeSingle();
  if (data?.customer_id) return data.customer_id;
  const c = await stripe("POST", "customers", { email, metadata: { user_id: uid } }, `cust-${uid}`);
  await admin.from("stripe_customers").upsert({ user_id: uid, customer_id: c.id });
  return c.id;
}

// ---------- запись подписки и тариф главного ----------
// deno-lint-ignore no-explicit-any
function seatsOf(sub: any): { director: number; member: number; interval: Interval; periodEnd: number } {
  let director = 0, member = 0, interval: Interval = "month", periodEnd = Number(sub.current_period_end ?? 0);
  // deno-lint-ignore no-explicit-any
  for (const it of (sub.items?.data ?? []) as any[]) {
    const lk = String(it.price?.lookup_key ?? "");
    const q = Number(it.quantity ?? 0);
    if (lk.startsWith("kimaro_biz_director_")) director += q;
    if (lk.startsWith("kimaro_biz_member_")) member += q;
    if (it.price?.recurring?.interval === "year") interval = "year";
    periodEnd = Math.max(periodEnd, Number(it.current_period_end ?? 0)); // в новых версиях API срок лежит в позициях
  }
  return { director, member, interval, periodEnd: periodEnd * 1000 };
}

// deno-lint-ignore no-explicit-any
async function saveSub(sub: any) {
  let uid: string | null = sub.metadata?.user_id ?? null;
  if (!uid) {
    const { data } = await admin.from("stripe_customers").select("user_id").eq("customer_id", String(sub.customer)).maybeSingle();
    uid = data?.user_id ?? null;
  }
  if (!uid) {
    console.warn("stripe: unknown customer", String(sub.customer).slice(0, 20));
    return null;
  }
  const s = seatsOf(sub);
  await admin.from("stripe_subscriptions").upsert({
    subscription_id: sub.id,
    user_id: uid,
    customer_id: String(sub.customer),
    status: String(sub.status),
    interval: s.interval,
    director_seats: s.director,
    member_seats: s.member,
    current_period_end: s.periodEnd ? new Date(s.periodEnd).toISOString() : null,
    cancel_at_period_end: Boolean(sub.cancel_at_period_end),
    updated_at: new Date().toISOString(),
  });
  await applyBusiness(uid);
  return uid;
}

/** Главный с живой подпиской Бизнес — тариф business_director. Подписка кончилась — назад (с учётом Play). */
async function applyBusiness(uid: string) {
  const { data: subs } = await admin.from("stripe_subscriptions").select("status, current_period_end").eq("user_id", uid);
  let until = 0;
  for (const s of subs ?? []) {
    const end = s.current_period_end ? Date.parse(s.current_period_end) : 0;
    if (LIVE.has(s.status) && end > Date.now()) until = Math.max(until, end);
  }
  const { data: p } = await admin.from("profiles").select("plan, plan_source").eq("id", uid).maybeSingle();
  if (until) {
    await admin.from("profiles").update({
      plan: "business_director",
      plan_until: new Date(until + GRACE_MS).toISOString(),
      plan_source: "stripe",
    }).eq("id", uid);
  } else if (p?.plan_source === "stripe") {
    await admin.from("profiles").update({ plan: "free", plan_until: null, plan_source: "manual" }).eq("id", uid);
    await applyPlan(admin, uid); // вдруг есть Plus/Pro из Google Play
  }
}

async function liveSub(uid: string) {
  const { data } = await admin.from("stripe_subscriptions").select("subscription_id, status, current_period_end")
    .eq("user_id", uid).order("updated_at", { ascending: false });
  return (data ?? []).find((s) => LIVE.has(s.status) && (!s.current_period_end || Date.parse(s.current_period_end) > Date.now())) ?? null;
}

// ---------- подпись событий Stripe ----------
async function verifySignature(raw: string, header: string): Promise<boolean> {
  const parts = Object.fromEntries(header.split(",").map((kv) => kv.split("=", 2) as [string, string]));
  const t = Number(parts.t);
  if (!Number.isFinite(t) || Math.abs(Date.now() / 1000 - t) > 300) return false;
  const sigs = header.split(",").filter((kv) => kv.startsWith("v1=")).map((kv) => kv.slice(3));
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(WH_SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${t}.${raw}`)));
  const hex = Array.from(mac, (b) => b.toString(16).padStart(2, "0")).join("");
  return sigs.some((s) => {
    if (s.length !== hex.length) return false;
    let diff = 0;
    for (let i = 0; i < s.length; i++) diff |= s.charCodeAt(i) ^ hex.charCodeAt(i);
    return diff === 0;
  });
}

async function webhook(req: Request): Promise<Response> {
  if (!WH_SECRET || !KEY) return json({ error: "not_configured" }, 503);
  const raw = await req.text();
  if (!(await verifySignature(raw, req.headers.get("stripe-signature") ?? ""))) return json({ error: "signature" }, 400);
  // deno-lint-ignore no-explicit-any
  let ev: any;
  try {
    ev = JSON.parse(raw);
  } catch {
    return json({ error: "json" }, 400);
  }
  const { error: dup } = await admin.from("billing_events").insert({ id: `stripe:${ev.id}`, source: "stripe", type: String(ev.type) });
  if (dup?.code === "23505") return json({ ok: true, duplicate: true });
  try {
    const o = ev.data?.object ?? {};
    let subId: string | null = null;
    if (ev.type === "checkout.session.completed" && o.mode === "subscription") subId = o.subscription;
    else if (String(ev.type).startsWith("customer.subscription.")) subId = o.id;
    else if (ev.type === "invoice.paid" || ev.type === "invoice.payment_failed") {
      subId = o.subscription ?? o.parent?.subscription_details?.subscription ?? null;
    }
    if (subId) {
      // Всегда берём свежее состояние у Stripe — порядок событий не гарантирован
      const sub = await stripe("GET", `subscriptions/${encodeURIComponent(subId)}`, { expand: ["items.data.price"] });
      const uid = await saveSub(sub);
      if (uid) await admin.from("billing_events").update({ user_id: uid }).eq("id", `stripe:${ev.id}`);
      console.log("stripe", ev.type, uid?.slice(0, 8) ?? "-", sub.status);
    }
    return json({ ok: true });
  } catch (e) {
    console.error("stripe webhook", String(e).slice(0, 300));
    await admin.from("billing_events").delete().eq("id", `stripe:${ev.id}`); // Stripe повторит
    return json({ error: "retry" }, 500);
  }
}

const intOr = (v: unknown, def: number) => (Number.isInteger(v) ? Number(v) : def);

async function userAction(req: Request): Promise<Response> {
  if (Number(req.headers.get("content-length") ?? 0) > 4096) return json({ error: "too_big" }, 413);
  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const uid = auth.user.id;
  if (!KEY) return json({ error: "not_configured" }, 503);
  // deno-lint-ignore no-explicit-any
  let b: any = {};
  try {
    b = await req.json();
  } catch { /* пусто */ }
  const { data: banned } = await admin.from("profiles").select("banned").eq("id", uid).maybeSingle();
  if (banned?.banned) return json({ error: "banned" }, 403);

  const directors = intOr(b.directors, 1);
  const members = intOr(b.members, 0);
  const seatsOk = directors >= 1 && directors <= MAX_SEATS && members >= 0 && members <= MAX_SEATS;

  try {
    if (b.action === "checkout") {
      const iv: Interval = b.interval === "year" ? "year" : "month";
      if (!seatsOk) return json({ error: "seats" }, 400); // исполнители — только при директоре
      if (await liveSub(uid)) return json({ error: "exists" }, 409); // места меняются через seats
      const p = await prices(iv);
      const customer = await customerFor(uid, auth.user.email);
      const s = await stripe("POST", "checkout/sessions", {
        mode: "subscription",
        customer,
        client_reference_id: uid,
        line_items: [{ price: p.director, quantity: directors }, ...(members > 0 ? [{ price: p.member, quantity: members }] : [])],
        subscription_data: { metadata: { user_id: uid } },
        allow_promotion_codes: true,
        billing_address_collection: "auto",
        success_url: `${SITE}?business=success`,
        cancel_url: `${SITE}?business=cancel`,
      });
      return json({ url: s.url });
    }

    if (b.action === "seats") {
      if (!seatsOk) return json({ error: "seats" }, 400);
      const live = await liveSub(uid);
      if (!live) return json({ error: "no_subscription" }, 404);
      const sub = await stripe("GET", `subscriptions/${encodeURIComponent(live.subscription_id)}`, { expand: ["items.data.price"] });
      const iv: Interval = seatsOf(sub).interval;
      const p = await prices(iv);
      // deno-lint-ignore no-explicit-any
      const items: any[] = [];
      for (const seat of ["director", "member"] as Seat[]) {
        const want = seat === "director" ? directors : members;
        // deno-lint-ignore no-explicit-any
        const cur = (sub.items?.data ?? []).find((it: any) => String(it.price?.lookup_key ?? "").startsWith(`kimaro_biz_${seat}_`));
        if (cur) items.push(want > 0 ? { id: cur.id, quantity: want } : { id: cur.id, deleted: true });
        else if (want > 0) items.push({ price: p[seat], quantity: want });
      }
      const updated = await stripe("POST", `subscriptions/${encodeURIComponent(live.subscription_id)}`, {
        items,
        proration_behavior: "create_prorations", // доплата/возврат за остаток периода
        expand: ["items.data.price"],
      });
      await saveSub(updated);
      return json({ ok: true, directors, members });
    }

    if (b.action === "portal") {
      const { data } = await admin.from("stripe_customers").select("customer_id").eq("user_id", uid).maybeSingle();
      if (!data?.customer_id) return json({ error: "no_customer" }, 404);
      const s = await stripe("POST", "billing_portal/sessions", { customer: data.customer_id, return_url: SITE });
      return json({ url: s.url });
    }

    if (b.action === "prices") {
      // Для страницы тарифов: цены мест (публичные, как на витрине)
      return json({ director: SEAT.director, member: SEAT.member, year_discount: YEAR_DISCOUNT, currency: "usd" });
    }
  } catch (e) {
    console.error("stripe action", String(b.action).slice(0, 20), String(e).slice(0, 300));
    return json({ error: "stripe" }, 502);
  }
  return json({ error: "action" }, 400);
}

Deno.serve(async (req) => {
  const h = cors(req);
  if (req.method === "OPTIONS") return new Response(null, { status: h["Access-Control-Allow-Origin"] ? 204 : 403, headers: h });
  if (req.method !== "POST") return json({ error: "method" }, 405);
  // События от Stripe приходят с подписью, без входа юзера
  const res = req.headers.has("stripe-signature") ? await webhook(req) : await userAction(req);
  for (const [k, v] of Object.entries(h)) res.headers.set(k, v);
  return res;
});
