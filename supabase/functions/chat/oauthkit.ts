// Копия functions/connect/oauthkit.ts — держать одинаковыми.
// Этап 6.4: вход в Figma и Spotify (OAuth). Общий код (копия в functions/chat/oauthkit.ts — держать одинаковыми).
// Токены хранятся только зашифрованными (таблица plugin_tokens закрыта для клиентов).
// deno-lint-ignore-file no-explicit-any
export type Provider = "figma" | "spotify";
type Conf = { id: string; secret: string; auth: string; token: string; refresh: string; scope: string; sep: string };

const env = (k: string) => Deno.env.get(k) ?? "";
export const PROVIDERS: Record<Provider, Conf> = {
  figma: {
    id: env("FIGMA_CLIENT_ID"),
    secret: env("FIGMA_CLIENT_SECRET"),
    auth: "https://www.figma.com/oauth",
    token: "https://api.figma.com/v1/oauth/token",
    refresh: "https://api.figma.com/v1/oauth/refresh",
    scope: env("FIGMA_SCOPES") || "current_user:read file_content:read",
    sep: " ",
  },
  spotify: {
    id: env("SPOTIFY_CLIENT_ID"),
    secret: env("SPOTIFY_CLIENT_SECRET"),
    auth: "https://accounts.spotify.com/authorize",
    token: "https://accounts.spotify.com/api/token",
    refresh: "https://accounts.spotify.com/api/token",
    scope: "user-read-email user-read-private playlist-read-private playlist-modify-private playlist-modify-public " +
      "user-read-playback-state user-modify-playback-state user-read-currently-playing user-library-read",
    sep: " ",
  },
};
export const isProvider = (p: unknown): p is Provider => p === "figma" || p === "spotify";
export const configured = (p: Provider) => Boolean(PROVIDERS[p].id && PROVIDERS[p].secret);
export const REDIRECT = Deno.env.get("CONNECT_REDIRECT_URL") ?? `${Deno.env.get("SUPABASE_URL")}/functions/v1/connect`;
export const SITE_URL = (Deno.env.get("SITE_URL") ?? "https://ahmetorunov743.github.io/bot/").replace(/\/?$/, "/");
const SECRET = Deno.env.get("PLUGIN_SECRET_KEY") ?? Deno.env.get("GITHUB_TOKEN_KEY") ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const enc = new TextEncoder();
const dec = new TextDecoder();
const b64 = (u: Uint8Array) => {
  let s = "";
  for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000));
  return btoa(s);
};
const unb64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const b64url = (u: Uint8Array) => b64(u).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const unb64url = (s: string) => unb64(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));

async function hkdf(info: string, usage: "aes" | "hmac"): Promise<CryptoKey> {
  const base = await crypto.subtle.importKey("raw", enc.encode(SECRET), "HKDF", false, ["deriveKey"]);
  const p = { name: "HKDF", hash: "SHA-256", salt: enc.encode("kimaro-plugins-v1"), info: enc.encode(info) };
  return usage === "aes"
    ? crypto.subtle.deriveKey(p, base, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"])
    : crypto.subtle.deriveKey(p, base, { name: "HMAC", hash: "SHA-256", length: 256 }, false, ["sign", "verify"]);
}
async function seal(plain: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await hkdf("token", "aes"), enc.encode(plain)));
  const out = new Uint8Array(12 + ct.length);
  out.set(iv);
  out.set(ct, 12);
  return b64(out);
}
async function open(s: string): Promise<string> {
  const raw = unb64(s);
  return dec.decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.slice(0, 12) }, await hkdf("token", "aes"), raw.slice(12)));
}

/** Подписанный state на 10 минут: кто, какой сервис, куда вернуть (сайт/приложение) */
export async function makeState(userId: string, p: Provider, app: boolean): Promise<string> {
  const body = enc.encode(JSON.stringify({ u: userId, p, a: app ? 1 : 0, e: Date.now() + 10 * 60_000, n: b64url(crypto.getRandomValues(new Uint8Array(9))) }));
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", await hkdf("state", "hmac"), body));
  return `${b64url(body)}.${b64url(sig)}`;
}
export async function readState(t: string): Promise<{ u: string; p: Provider; a: number } | null> {
  const [p, s] = String(t ?? "").split(".");
  if (!p || !s || t.length > 600) return null;
  try {
    const body = unb64url(p);
    if (!(await crypto.subtle.verify("HMAC", await hkdf("state", "hmac"), unb64url(s), body))) return null;
    const d = JSON.parse(dec.decode(body));
    return typeof d.u === "string" && isProvider(d.p) && d.e > Date.now() ? d : null;
  } catch {
    return null;
  }
}

export function authorizeUrl(p: Provider, state: string): string {
  const c = PROVIDERS[p];
  const u = new URL(c.auth);
  u.searchParams.set("client_id", c.id);
  u.searchParams.set("redirect_uri", REDIRECT);
  u.searchParams.set("response_type", "code");
  u.searchParams.set("scope", c.scope);
  u.searchParams.set("state", state);
  if (p === "spotify") u.searchParams.set("show_dialog", "true");
  return u.toString();
}

type Tok = { access_token?: string; refresh_token?: string; expires_in?: number; error?: string; user_id_string?: string };
async function tokenReq(p: Provider, url: string, params: Record<string, string>): Promise<Tok> {
  const c = PROVIDERS[p];
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded", Authorization: `Basic ${btoa(`${c.id}:${c.secret}`)}` },
    body: new URLSearchParams(params),
    signal: AbortSignal.timeout(15_000),
  });
  return await r.json().catch(() => ({ error: `http ${r.status}` }));
}
export const exchangeCode = (p: Provider, code: string) =>
  tokenReq(p, PROVIDERS[p].token, { code, grant_type: "authorization_code", redirect_uri: REDIRECT });

export async function saveTokens(admin: any, userId: string, p: Provider, t: Tok, account: string | null, keepRefresh?: string | null) {
  const row: Record<string, unknown> = {
    user_id: userId,
    provider: p,
    token_enc: await seal(t.access_token!),
    expires_at: new Date(Date.now() + ((t.expires_in ?? 3600) - 60) * 1000).toISOString(),
  };
  if (t.refresh_token) row.refresh_enc = await seal(t.refresh_token);
  else if (keepRefresh !== undefined) row.refresh_enc = keepRefresh;
  if (account) row.account = account.slice(0, 200);
  await admin.from("plugin_tokens").upsert(row);
}

/** Рабочий токен (с автообновлением) или null, если не подключено/выключено */
export async function getToken(admin: any, userId: string, p: Provider, requireEnabled = true): Promise<string | null> {
  if (!configured(p)) return null;
  if (requireEnabled) {
    const { data: e } = await admin.from("user_plugins").select("enabled").eq("user_id", userId).eq("plugin", p).maybeSingle();
    if (!e?.enabled) return null;
  }
  const { data: r } = await admin.from("plugin_tokens").select("token_enc, refresh_enc, expires_at").eq("user_id", userId).eq("provider", p).maybeSingle();
  if (!r) return null;
  try {
    if (!r.expires_at || Date.parse(r.expires_at) < Date.now()) {
      if (!r.refresh_enc) return null;
      const t = await tokenReq(p, PROVIDERS[p].refresh, { grant_type: "refresh_token", refresh_token: await open(r.refresh_enc) });
      if (!t.access_token) return null;
      await saveTokens(admin, userId, p, t, null, r.refresh_enc);
      return t.access_token;
    }
    return await open(r.token_enc);
  } catch {
    return null;
  }
}

/** Имя аккаунта для показа в плагинах */
export async function whoAmI(p: Provider, token: string): Promise<string | null> {
  try {
    const r = await fetch(p === "figma" ? "https://api.figma.com/v1/me" : "https://api.spotify.com/v1/me", {
      headers: { Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(10_000),
    });
    if (!r.ok) return null;
    const d = await r.json();
    return p === "figma" ? (d.email ?? d.handle ?? null) : (d.display_name ?? d.email ?? d.id ?? null);
  } catch {
    return null;
  }
}
