import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { getUserToken, revokeToken } from "./github.ts";

// Удаление аккаунта целиком: GitHub-токен отзываем, потом auth.users -> каскадом все данные.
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

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (Number(req.headers.get("content-length") ?? 0) > 1024) return json({ error: "too_big" }, 413);
  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user) return json({ error: "unauthorized" }, 401);

  // deno-lint-ignore no-explicit-any
  let body: any = {};
  try {
    body = await req.json();
  } catch { /* пусто */ }
  if (body.action !== "delete") return json({ error: "action" }, 400);

  const uid = auth.user.id;
  // Отзываем доступ к GitHub, пока токен ещё есть
  const gh = await getUserToken(admin, uid, false).catch(() => null);
  if (gh) await revokeToken(gh);
  // Файлы в Storage каскадом не удаляются — чистим папки images/, uploads/ и outputs/{uid}/ сами
  for (const name of ["images", "uploads", "outputs"]) {
    const bucket = admin.storage.from(name);
    for (let i = 0; i < 50; i++) {
      const { data: files, error: lsErr } = await bucket.list(uid, { limit: 1000 });
      if (lsErr) {
        console.error("list files failed", name, lsErr.message);
        return json({ error: "delete" }, 500);
      }
      if (!files?.length) break;
      const { error: rmErr } = await bucket.remove(files.map((f) => `${uid}/${f.name}`));
      if (rmErr) {
        console.error("remove files failed", name, rmErr.message);
        return json({ error: "delete" }, 500);
      }
    }
  }
  // Все таблицы ссылаются на auth.users с on delete cascade — удалится всё
  const { error: delErr } = await admin.auth.admin.deleteUser(uid);
  if (delErr) {
    console.error("delete user failed", delErr.message);
    return json({ error: "delete" }, 500);
  }
  console.log("account deleted", uid.slice(0, 8));
  return json({ deleted: true });
}));
