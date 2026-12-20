// Google Play: проверка подписок у Google и пересчёт тарифа. Один и тот же файл лежит в billing и play-rtdn.
// Секрет: GOOGLE_PLAY_SERVICE_ACCOUNT — JSON сервисного аккаунта из Play Console (API access).
// Клиенту plan/plan_until менять нельзя — всё решает сервер по ответу Google.

export const PACKAGE = Deno.env.get("PLAY_PACKAGE_NAME") ?? "com.orvena.kimaro";
export const PRODUCTS: Record<string, "plus" | "pro"> = {
  [Deno.env.get("PLAY_PRODUCT_PLUS") ?? "kimaro_plus"]: "plus",
  [Deno.env.get("PLAY_PRODUCT_PRO") ?? "kimaro_pro"]: "pro",
};
const RANK: Record<string, number> = { free: 0, plus: 1, pro: 2, business_member: 3, business_director: 3 };
// Запас после даты продления, пока не пришло событие от Google (автопродление обычно сразу)
const GRACE_MS = 24 * 3600_000;
export const ACTIVE = new Set(["SUBSCRIPTION_STATE_ACTIVE", "SUBSCRIPTION_STATE_IN_GRACE_PERIOD", "SUBSCRIPTION_STATE_CANCELED"]);
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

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
export const playConfigured = () => sa !== null;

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

/** Подписка по токену. null — токен левый/неизвестный Google. */
// deno-lint-ignore no-explicit-any
export async function fetchSub(token: string): Promise<any | null> {
  const res = await fetch(`${API}/subscriptionsv2/tokens/${encodeURIComponent(token)}`, {
    headers: { Authorization: `Bearer ${await googleToken()}` },
    signal: AbortSignal.timeout(15_000),
  });
  if (res.status === 404 || res.status === 400 || res.status === 410) return null;
  if (!res.ok) throw new Error(`google play ${res.status}: ${(await res.text()).slice(0, 200)}`);
  return await res.json();
}

export async function acknowledge(productId: string, token: string) {
  const res = await fetch(`${API}/subscriptions/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(token)}:acknowledge`, {
    method: "POST",
    headers: { Authorization: `Bearer ${await googleToken()}`, "Content-Type": "application/json" },
    body: "{}",
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) console.error("acknowledge", res.status, (await res.text()).slice(0, 200));
}

export type Checked = {
  plan: "plus" | "pro";
  productId: string;
  basePlanId: string | null;
  offerId: string | null;
  state: string;
  expires: number;
  orderId: string | null;
  test: boolean;
  trial: boolean;
  autoRenewing: boolean | null;
  active: boolean;
  ackPending: boolean;
  owner: string | null; // id юзера, переданный приложением в Google при оплате
};

// deno-lint-ignore no-explicit-any
export function parseSub(d: any): Checked | null {
  // deno-lint-ignore no-explicit-any
  const items = (d.lineItems ?? []) as any[];
  const item = items.find((i) => Object.hasOwn(PRODUCTS, String(i.productId)));
  if (!item) return null;
  const expires = Date.parse(String(item.expiryTime ?? "")) || 0;
  const state = String(d.subscriptionState ?? "");
  const offerId = item.offerDetails?.offerId ? String(item.offerDetails.offerId) : null;
  const ext = String(d.externalAccountIdentifiers?.obfuscatedExternalAccountId ?? "");
  return {
    plan: PRODUCTS[String(item.productId)],
    productId: String(item.productId),
    basePlanId: item.offerDetails?.basePlanId ? String(item.offerDetails.basePlanId) : null,
    offerId,
    state,
    expires,
    orderId: d.latestOrderId ? String(d.latestOrderId) : null,
    test: Boolean(d.testPurchase),
    // Сейчас идёт бесплатный период (поле offerPhase есть в новых ответах Google; иначе по названию акции)
    trial: item.offerPhase ? Boolean(item.offerPhase.freeTrial) : /trial|free/i.test(offerId ?? ""),
    autoRenewing: typeof item.autoRenewingPlan?.autoRenewEnabled === "boolean" ? item.autoRenewingPlan.autoRenewEnabled : null,
    active: ACTIVE.has(state) && expires > Date.now(),
    ackPending: d.acknowledgementState === "ACKNOWLEDGEMENT_STATE_PENDING",
    owner: UUID_RE.test(ext) ? ext.toLowerCase() : null,
  };
}

// deno-lint-ignore no-explicit-any
export async function store(admin: any, uid: string, token: string, c: Checked) {
  await admin.from("play_purchases").upsert({
    purchase_token: token,
    user_id: uid,
    product_id: c.productId,
    plan: c.plan,
    state: c.state,
    expires_at: c.expires ? new Date(c.expires).toISOString() : null,
    order_id: c.orderId,
    test: c.test,
    base_plan_id: c.basePlanId,
    offer_id: c.offerId,
    auto_renewing: c.autoRenewing,
    trial: c.trial,
    updated_at: new Date().toISOString(),
  });
}

/** Пересчитать тариф юзера по его покупкам в Play. Ручной тариф и Бизнес со Stripe не ломаем, если они не хуже. */
// deno-lint-ignore no-explicit-any
export async function applyPlan(admin: any, uid: string) {
  const { data: rows } = await admin.from("play_purchases").select("plan, expires_at, state").eq("user_id", uid);
  let best: { plan: "plus" | "pro"; until: number } | null = null;
  for (const r of rows ?? []) {
    const until = r.expires_at ? Date.parse(r.expires_at) : 0;
    if (!ACTIVE.has(r.state) || until <= Date.now()) continue;
    if (!best || RANK[r.plan] > RANK[best.plan] || (r.plan === best.plan && until > best.until)) {
      best = { plan: r.plan, until };
    }
  }
  const { data: p } = await admin.from("profiles").select("plan, plan_until, plan_source").eq("id", uid).maybeSingle();
  const otherUntil = p?.plan_until ? Date.parse(p.plan_until) : Infinity;
  const otherActive = p && p.plan_source !== "play" && p.plan !== "free" && otherUntil > Date.now();
  if (otherActive && (!best || (RANK[p.plan] ?? 0) >= RANK[best.plan])) return; // ручной тариф / Бизнес круче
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

/** Проверить токен у Google, записать и пересчитать тариф. Возвращает разобранную подписку или null. */
// deno-lint-ignore no-explicit-any
export async function refreshToken(admin: any, uid: string, token: string): Promise<Checked | null> {
  const d = await fetchSub(token);
  const c = d ? parseSub(d) : null;
  if (c) {
    await store(admin, uid, token, c);
    if (c.active && c.ackPending) await acknowledge(c.productId, token);
  } else {
    await admin.from("play_purchases").update({ state: "INVALID", updated_at: new Date().toISOString() }).eq("purchase_token", token);
  }
  await applyPlan(admin, uid);
  return c;
}
