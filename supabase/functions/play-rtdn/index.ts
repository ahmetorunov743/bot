import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { createRemoteJWKSet, jwtVerify } from "npm:jose@5";
import { fetchSub, PACKAGE, parseSub, playConfigured, refreshToken, UUID_RE } from "./play.ts";

// События Google Play (Real-time developer notifications) через Pub/Sub push:
// продление, отмена, пауза, неудачная оплата, возврат денег.
// Содержимому события НЕ доверяем: берём из него только purchaseToken и сами спрашиваем Google о статусе.
// Вход защищён подписью Google (OIDC-токен Pub/Sub), аудитория — адрес этой функции.
// Необязательный секрет PLAY_RTDN_SA_EMAIL — разрешить только этот сервисный аккаунт Pub/Sub.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const AUDIENCE = Deno.env.get("PLAY_RTDN_AUDIENCE") ?? `${Deno.env.get("SUPABASE_URL")}/functions/v1/play-rtdn`;
const SA_EMAIL = (Deno.env.get("PLAY_RTDN_SA_EMAIL") ?? "").trim().toLowerCase();
const JWKS = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));
const TOKEN_RE = /^[\w.\-:]{10,2000}$/;

// Pub/Sub повторяет доставку, пока не получит 2xx. На мусор отвечаем 204, чтобы он не крутился вечно.
const ok = () => new Response(null, { status: 204 });

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });
  if (Number(req.headers.get("content-length") ?? 0) > 16_384) return new Response(null, { status: 413 });

  const bearer = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  try {
    const { payload } = await jwtVerify(bearer, JWKS, {
      issuer: ["https://accounts.google.com", "accounts.google.com"],
      audience: AUDIENCE,
    });
    if (payload.email_verified !== true) throw new Error("email not verified");
    if (SA_EMAIL && String(payload.email ?? "").toLowerCase() !== SA_EMAIL) throw new Error("wrong sa");
  } catch (e) {
    console.warn("rtdn: bad auth", String(e).slice(0, 120));
    return new Response(null, { status: 401 });
  }

  // deno-lint-ignore no-explicit-any
  let msg: any = null;
  try {
    const body = await req.json();
    msg = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(String(body?.message?.data ?? "")), (c) => c.charCodeAt(0))));
    if (body?.message?.messageId) msg._id = String(body.message.messageId).slice(0, 100);
  } catch {
    return ok();
  }
  if (!msg || msg.packageName !== PACKAGE) return ok();
  if (msg.testNotification) {
    console.log("rtdn: test notification ok");
    return ok();
  }

  const token = String(msg.subscriptionNotification?.purchaseToken ?? msg.voidedPurchaseNotification?.purchaseToken ?? "");
  if (!TOKEN_RE.test(token)) return ok();
  const type = msg.subscriptionNotification ? `sub:${msg.subscriptionNotification.notificationType}` : "voided";

  if (!playConfigured()) {
    console.error("rtdn: GOOGLE_PLAY_SERVICE_ACCOUNT is not set");
    return new Response(null, { status: 503 }); // пусть Google повторит позже
  }

  // Повторная доставка того же события — пропускаем
  if (msg._id) {
    const { error } = await admin.from("billing_events").insert({ id: `play:${msg._id}`, source: "play", type });
    if (error?.code === "23505") return ok();
  }

  try {
    // Чей токен: уже знаем по базе, иначе — по id юзера, который приложение передало Google при оплате
    const { data: row } = await admin.from("play_purchases").select("user_id").eq("purchase_token", token).maybeSingle();
    let uid: string | null = row?.user_id ?? null;
    if (!uid) {
      const d = await fetchSub(token);
      const c = d ? parseSub(d) : null;
      if (c?.owner && UUID_RE.test(c.owner)) {
        const { data: u } = await admin.auth.admin.getUserById(c.owner);
        if (u?.user && !u.user.is_anonymous) uid = u.user.id;
      }
    }
    if (!uid) return ok(); // не наша покупка или приложение ещё не прислало её — оно сверит само
    const c = await refreshToken(admin, uid, token);
    if (msg._id) await admin.from("billing_events").update({ user_id: uid }).eq("id", `play:${msg._id}`);
    console.log("rtdn", type, uid.slice(0, 8), c?.plan ?? "-", c?.state ?? "invalid");
    return ok();
  } catch (e) {
    console.error("rtdn error", String(e).slice(0, 300));
    // Google не ответил — снимаем отметку, чтобы повторная доставка обработалась
    if (msg._id) await admin.from("billing_events").delete().eq("id", `play:${msg._id}`);
    return new Response(null, { status: 500 });
  }
});
