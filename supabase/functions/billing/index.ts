import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// Подписки через Google Play. Приложение присылает purchaseToken, сервер сам спрашивает Google,
// реально ли оплачено, и только тогда включает тариф. Клиенту plan/plan_until менять нельзя.
// Секрет: GOOGLE_PLAY_SERVICE_ACCOUNT — JSON сервисного аккаунта из Play Console (API access).
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const PACKAGE = Deno.env.get("PLAY_PACKAGE_NAME") ?? "com.koreshsrayona.koresh";
const PRODUCTS: Record<string, "plus" | "pro"> = {
  [Deno.env.get("PLAY_PRODUCT_PLUS") ?? "koresh_plus"]: "plus",
  [Deno.env.get("PLAY_PRODUCT_PRO") ?? "koresh_pro"]: "pro",
};
const RANK = { free: 0, plus: 1, pro: 2 } as const;
// Запас после даты продления, пока приложение не синхронизировалось (автопродление обычно сразу)
const GRACE_MS = 24 * 3600_000;
const ACTIVE = new Set(["SUBSCRIPTION_STATE_ACTIVE", "SUBSCRIPTION_STATE_IN_GRACE_PERIOD", "SUBSCRIPTION_STATE_CANCELED"]);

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

// ---------- доступ к Google Play Developer API по сервисному аккаунту ----------
let sa: { client_email: string; private_key: string } | null = null;
try {
  const raw = Deno.env.get("GOOGLE_PLAY_SERVICE_ACCOUNT");
  if (raw) {
    const j = JSON.parse(raw);
    if (j.client_email && j.private_key) sa = { client_email: j.client_email, private_key: j.private_key };
  }
} catch {
  console.error("GOOGLE_PLAY_SERVICE_ACCOUNT is not valid JSON");
}

let gToken: { value: string; until: number } | null = null;
const b64url = (b: Uint8Array | string) =>
  btoa(typeof b === "string" ? unescape(encodeURIComponent(b)) : String.fromCharCode(...b))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function googleToken(): Promise<string> {
  if (gToken && gToken.until > Date.now()) return gToken.value;
  const pem = sa!.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({
    iss: sa!.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${head}.${claim}`)));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${head}.${claim}.${b64url(sig)}` }),
    signal: AbortSignal.timeout(15_000),
  });
  const d = await res.json().catch(() => ({}));
  if (!res.ok || !d.access_token) throw new Error(`google auth ${res.status}`);
  gToken = { value: d.access_token, until: Date.now() + (Number(d.expires_in ?? 3600) - 120) * 1000 };
  return gToken.value;
}

const API = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${PACKAGE}/purchases`;

// deno-lint-ignore no-explicit-any
async function fetchSub(token: string): Promise<any | null> {
  const res = await fetch(`${API}/subscriptionsv2/tokens/${encodeURIComponent(token)}`, {
    headers: { Authorization: `Bearer ${await googleToken()}` },
    signal: AbortSignal.timeout(15_000),
  });
  if (res.status === 404 || res.status === 400 || res.status === 410) return null; // токен левый
  if (!res.ok) throw new Error(`google play ${res.status}: ${(await res.text()).slice(0, 200)}`);
  return await res.json();
}

async function acknowledge(productId: string, token: string) {
  const res = await fetch(`${API}/subscriptions/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(token)}:acknowledge`, {
    method: "POST",
    headers: { Authorization: `Bearer ${await googleToken()}`, "Content-Type": "application/json" },
    body: "{}",
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) console.error("acknowledge", res.status, (await res.text()).slice(0, 200));
}

type Checked = { plan: "plus" | "pro"; productId: string; state: string; expires: number; orderId: string | null; test: boolean; active: boolean };

// deno-lint-ignore no-explicit-any
function parseSub(d: any): Checked | null {
  // deno-lint-ignore no-explicit-any
  const items = (d.lineItems ?? []) as any[];
  const item = items.find((i) => Object.hasOwn(PRODUCTS, String(i.productId)));
  if (!item) return null;
  const expires = Date.parse(String(item.expiryTime ?? "")) || 0;
  const state = String(d.subscriptionState ?? "");
  return {
    plan: PRODUCTS[String(item.productId)],
    productId: String(item.productId),
    state,
    expires,
    orderId: d.latestOrderId ? String(d.latestOrderId) : null,
    test: Boolean(d.testPurchase),
    active: ACTIVE.has(state) && expires > Date.now(),
  };
}

/** Пересчитать тариф юзера по его покупкам. Ручной тариф от админа не ломаем, если он лучше. */
async function applyPlan(uid: string) {
  const { data: rows } = await admin.from("play_purchases").select("plan, expires_at, state").eq("user_id", uid);
  let best: { plan: "plus" | "pro"; until: number } | null = null;
  for (const r of rows ?? []) {
    const until = r.expires_at ? Date.parse(r.expires_at) : 0;
    if (!ACTIVE.has(r.state) || until <= Date.now()) continue;
    if (!best || RANK[r.plan as "plus" | "pro"] > RANK[best.plan] || (r.plan === best.plan && until > best.until)) {
      best = { plan: r.plan, until };
    }
  }
  const { data: p } = await admin.from("profiles").select("plan, plan_until, plan_source").eq("id", uid).maybeSingle();
  const manualUntil = p?.plan_until ? Date.parse(p.plan_until) : Infinity;
  const manualActive = p && p.plan_source !== "play" && p.plan !== "free" && manualUntil > Date.now();
  if (manualActive && (!best || RANK[p.plan as "plus" | "pro"] >= RANK[best.plan])) return; // ручной тариф круче
  if (best) {
    await admin.from("profiles").update({
      plan: best.plan,
      plan_until: new Date(best.until + GRACE_MS).toISOString(),
      plan_source: "play",
    }).eq("id", uid);
  } else if (p?.plan_source === "play") {
    await admin.from("profiles").update({ plan: "free", plan_until: null, plan_source: "manual" }).eq("id", uid);
  }
}

async function store(uid: string, token: string, c: Checked) {
  await admin.from("play_purchases").upsert({
    purchase_token: token,
    user_id: uid,
    product_id: c.productId,
    plan: c.plan,
    state: c.state,
    expires_at: c.expires ? new Date(c.expires).toISOString() : null,
    order_id: c.orderId,
    test: c.test,
    updated_at: new Date().toISOString(),
  });
}

async function currentPlan(uid: string) {
  const { data } = await admin.from("profiles").select("plan, plan_until").eq("id", uid).maybeSingle();
  return { plan: data?.plan ?? "free", plan_until: data?.plan_until ?? null };
}

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 8192) return json({ error: "too_big" }, 413);
  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user || auth.user.is_anonymous) return json({ error: "unauthorized" }, 401);
  const uid = auth.user.id;

  // deno-lint-ignore no-explicit-any
  let body: any = {};
  try {
    body = await req.json();
  } catch { /* пусто */ }

  if (!sa) {
    console.error("GOOGLE_PLAY_SERVICE_ACCOUNT is not set");
    return json({ error: "not_configured" }, 503);
  }

  try {
    if (body.action === "verify") {
      const token = typeof body.token === "string" ? body.token.trim() : "";
      if (!token || token.length > 2000 || !/^[\w.\-:]+$/.test(token)) return json({ error: "token" }, 400);
      // Токен уже привязан к другому аккаунту — не даём «поделиться» подпиской
      const { data: owner } = await admin.from("play_purchases").select("user_id").eq("purchase_token", token).maybeSingle();
      if (owner && owner.user_id !== uid) return json({ error: "taken" }, 403);
      const d = await fetchSub(token);
      if (!d) return json({ error: "invalid" }, 400);
      // Покупка должна быть сделана из этого аккаунта (приложение передаёт id юзера в Google при оплате)
      const ext = d.externalAccountIdentifiers?.obfuscatedExternalAccountId;
      if (ext && ext !== uid) return json({ error: "taken" }, 403);
      const c = parseSub(d);
      if (!c) return json({ error: "product" }, 400);
      await store(uid, token, c);
      if (c.active && d.acknowledgementState === "ACKNOWLEDGEMENT_STATE_PENDING") await acknowledge(c.productId, token);
      // Переход Plus -> Pro: старый токен Google помечает linkedPurchaseToken — он сам истечёт
      await applyPlan(uid);
      console.log("play verify", uid.slice(0, 8), c.plan, c.state, c.test ? "test" : "");
      return json({ ok: c.active, state: c.state, ...(await currentPlan(uid)) });
    }

    if (body.action === "sync") {
      const { data: rows } = await admin.from("play_purchases").select("purchase_token")
        .eq("user_id", uid).order("updated_at", { ascending: false }).limit(5);
      for (const r of rows ?? []) {
        const d = await fetchSub(r.purchase_token).catch((e) => {
          console.error("sync", String(e).slice(0, 200));
          return undefined;
        });
        if (d === undefined) continue; // Google не ответил — оставляем как было
        const c = d ? parseSub(d) : null;
        if (c) await store(uid, r.purchase_token, c);
        else await admin.from("play_purchases").update({ state: "INVALID", updated_at: new Date().toISOString() }).eq("purchase_token", r.purchase_token);
      }
      if (rows?.length) await applyPlan(uid);
      return json({ ok: true, ...(await currentPlan(uid)) });
    }
  } catch (e) {
    console.error("billing error", String(e).slice(0, 300));
    return json({ error: "google" }, 502);
  }
  return json({ error: "action" }, 400);
}));
