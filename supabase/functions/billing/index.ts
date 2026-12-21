import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// Подписки через Google Play. Приложение присылает purchaseToken, сервер сам спрашивает Google,
// реально ли оплачено, и только тогда включает тариф. Продления и отмены приходят ещё и в play-rtdn.
import { applyPlan, parseSub, fetchSub, playConfigured, refreshToken, store, acknowledge } from "./play.ts";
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

  if (!playConfigured()) {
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
      await store(admin, uid, token, c);
      if (c.active && c.ackPending) await acknowledge(c.productId, token);
      // Переход Plus -> Pro: старый токен Google помечает linkedPurchaseToken — он сам истечёт
      await applyPlan(admin, uid);
      console.log("play verify", uid.slice(0, 8), c.plan, c.state, c.test ? "test" : "");
      return json({ ok: c.active, state: c.state, ...(await currentPlan(uid)) });
    }

    if (body.action === "sync") {
      const { data: rows } = await admin.from("play_purchases").select("purchase_token")
        .eq("user_id", uid).order("updated_at", { ascending: false }).limit(5);
      for (const r of rows ?? []) {
        // Google не ответил — оставляем как было
        await refreshToken(admin, uid, r.purchase_token).catch((e) => console.error("sync", String(e).slice(0, 200)));
      }
      if (rows?.length) await applyPlan(admin, uid);
      return json({ ok: true, ...(await currentPlan(uid)) });
    }
  } catch (e) {
    console.error("billing error", String(e).slice(0, 300));
    return json({ error: "google" }, 502);
  }
  return json({ error: "action" }, 400);
}));
