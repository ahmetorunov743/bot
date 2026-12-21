import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { type Member, presence, type Role, workAction } from "./work.ts";
import { moneyAction } from "./money.ts";
import { dataAction } from "./data.ts";

// Бизнес (этап 4): компания, отделы, роли, приглашения, живая панель.
// Таблицы закрыты от приложения (RLS без политик), всё идёт через эту функцию — она сама проверяет роль.
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (error: string, status = 400) => json({ error }, status);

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

const ROLES: Role[] = ["owner", "ceo", "director", "member"];
const LEADS = new Set<Role>(["owner", "ceo"]); // видят всю компанию
const KINDS = ["exec", "sales", "warehouse", "accounting", "hr", "other"];
const LIVE = new Set(["active", "trialing", "past_due"]);
const TRANSFER_DAYS = 30;
const EMAIL_RE = /^[^\s@]{1,64}@[^\s@]{1,190}\.[a-z]{2,}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const uuid = (v: unknown) => (typeof v === "string" && UUID_RE.test(v) ? v : null);
const email = (v: unknown) => {
  const e = str(v, 254).toLowerCase();
  return EMAIL_RE.test(e) ? e : null;
};

// deno-lint-ignore no-explicit-any
type Company = { id: string; name: string; payer_id: string; owner_id: string | null; data_source: string; created_at: string; rules: any };

// deno-lint-ignore no-explicit-any
async function must<T>(q: PromiseLike<{ data: T; error: any }>): Promise<T> {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}

async function liveSeats(payer: string) {
  const subs = await must(admin.from("stripe_subscriptions")
    .select("status, current_period_end, director_seats, member_seats").eq("user_id", payer));
  // deno-lint-ignore no-explicit-any
  const s = (subs as any[]).find((r) => LIVE.has(r.status) && (!r.current_period_end || Date.parse(r.current_period_end) > Date.now()));
  return s ? { directors: Number(s.director_seats), members: Number(s.member_seats) } : null;
}

async function membersOf(companyId: string): Promise<Member[]> {
  return await must(admin.from("company_members")
    .select("id, company_id, user_id, email, role, department_id, title, status, joined_at").eq("company_id", companyId)) as Member[];
}

const used = (ms: Member[]) => ({
  directors: ms.filter((m) => m.role !== "member").length,
  members: ms.filter((m) => m.role === "member").length,
});

const applyUser = (uid: string | null) => uid ? admin.rpc("biz_apply_user", { p_user: uid }) : Promise.resolve();

async function names(ids: string[]): Promise<Record<string, string>> {
  if (!ids.length) return {};
  const rows = await must(admin.from("profiles").select("id, name").in("id", ids)) as { id: string; name: string | null }[];
  return Object.fromEntries(rows.map((r) => [r.id, r.name ?? ""]));
}

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return fail("method", 405);
  if (Number(req.headers.get("content-length") ?? 0) > 40960) return fail("too_big", 413); // ответ папки компании до ~8000 символов
  const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error } = await admin.auth.getUser(jwt);
  if (error || !auth.user) return fail("unauthorized", 401);
  const uid = auth.user.id;
  // Почту из приглашения принимаем только подтверждённую
  const myEmail = auth.user.email_confirmed_at && auth.user.email ? auth.user.email.toLowerCase() : null;

  // deno-lint-ignore no-explicit-any
  let b: any = {};
  try {
    b = await req.json();
  } catch { /* пусто */ }

  try {
    const me = await must(admin.from("company_members")
      .select("id, company_id, user_id, email, role, department_id, title, status, joined_at")
      .eq("user_id", uid).eq("status", "active").maybeSingle()) as Member | null;
    const company = me
      ? await must(admin.from("companies").select("id, name, payer_id, owner_id, data_source, created_at, rules").eq("id", me.company_id).single()) as Company
      : null;
    const isOwner = me?.role === "owner";

    switch (b.action) {
      // ---------- кто я и что мне доступно ----------
      case "me": {
        const invites = myEmail && !me
          ? await must(admin.from("company_members").select("id, role, department_id, title, companies(name), departments(name)")
            .eq("email", myEmail).eq("status", "invited"))
          : [];
        const paying = await must(admin.from("companies").select("id").eq("payer_id", uid).maybeSingle());
        const seats = await liveSeats(uid);
        const out: Record<string, unknown> = {
          invites,
          can_create: Boolean(seats && !paying && !me),
          email: myEmail,
        };
        if (me && company) {
          const ms = await membersOf(company.id);
          const ageDays = (Date.now() - Date.parse(company.created_at)) / 86400_000;
          out.company = { id: company.id, name: company.name, data_source: company.data_source, created_at: company.created_at };
          out.role = me.role;
          out.department_id = me.department_id;
          out.member_id = me.id;
          out.departments = await must(admin.from("departments").select("id, name, kind").eq("company_id", company.id).order("created_at"));
          if (isOwner) {
            out.seats = { ...(await liveSeats(company.payer_id) ?? { directors: 0, members: 0 }), used: used(ms) };
            out.transfer_after = new Date(Date.parse(company.created_at) + TRANSFER_DAYS * 86400_000).toISOString();
            out.can_transfer = ageDays >= TRANSFER_DAYS;
          }
        }
        return json(out);
      }

      // ---------- создать компанию (только тот, кто оплатил Бизнес) ----------
      case "create": {
        if (me) return fail("already_member", 409);
        const seats = await liveSeats(uid);
        if (!seats) return fail("no_subscription", 402);
        const name = str(b.name, 80);
        if (!name) return fail("name");
        const ownerEmail = b.owner_email ? email(b.owner_email) : myEmail;
        if (!ownerEmail) return fail("email");
        const self = ownerEmail === myEmail;
        const c = await must(admin.from("companies").insert({ name, payer_id: uid, owner_id: self ? uid : null })
          .select("id").single()) as { id: string };
        const { error: e2 } = await admin.from("company_members").insert({
          company_id: c.id, email: ownerEmail, role: "owner",
          user_id: self ? uid : null, status: self ? "active" : "invited", joined_at: self ? new Date().toISOString() : null,
        });
        if (e2) {
          await admin.from("companies").delete().eq("id", c.id);
          return fail(e2.message.includes("company_members_user_uidx") ? "already_member" : "create", 409);
        }
        if (self) await applyUser(uid);
        return json({ ok: true, id: c.id, invited: !self });
      }

      // ---------- приглашения ----------
      case "accept":
      case "decline": {
        const id = uuid(b.id);
        if (!id || !myEmail) return fail("invite");
        const inv = await must(admin.from("company_members").select("id, company_id, role, email, status")
          .eq("id", id).maybeSingle()) as Member | null;
        if (!inv || inv.email !== myEmail || inv.status !== "invited") return fail("invite", 404);
        if (b.action === "decline") {
          if (inv.role === "owner") return fail("owner_invite"); // главный не может отказаться — компания останется без главного
          await must(admin.from("company_members").delete().eq("id", id));
          return json({ ok: true });
        }
        if (me) return fail("already_member", 409);
        const { error: e } = await admin.from("company_members")
          .update({ user_id: uid, status: "active", joined_at: new Date().toISOString() }).eq("id", id);
        if (e) return fail("already_member", 409);
        if (inv.role === "owner") {
          await must(admin.from("companies").update({ owner_id: uid }).eq("id", inv.company_id));
        }
        await applyUser(uid);
        return json({ ok: true });
      }

      // ---------- отделы (только главный) ----------
      case "dept_save": {
        if (!isOwner || !company) return fail("forbidden", 403);
        const name = str(b.name, 60);
        const kind = KINDS.includes(b.kind) ? b.kind : "other";
        if (!name) return fail("name");
        const id = uuid(b.id);
        if (id) {
          await must(admin.from("departments").update({ name, kind }).eq("id", id).eq("company_id", company.id));
          return json({ ok: true, id });
        }
        const n = (await must(admin.from("departments").select("id").eq("company_id", company.id)) as unknown[]).length;
        if (n >= 50) return fail("too_many", 409);
        const d = await must(admin.from("departments").insert({ company_id: company.id, name, kind }).select("id").single()) as { id: string };
        return json({ ok: true, id: d.id });
      }
      case "dept_delete": {
        if (!isOwner || !company) return fail("forbidden", 403);
        const id = uuid(b.id);
        if (!id) return fail("id");
        const people = await must(admin.from("company_members").select("id").eq("department_id", id).eq("company_id", company.id)) as unknown[];
        if (people.length) return fail("dept_not_empty", 409);
        await must(admin.from("departments").delete().eq("id", id).eq("company_id", company.id));
        return json({ ok: true });
      }

      // ---------- люди (только главный) ----------
      case "invite":
      case "member_update": {
        if (!isOwner || !company) return fail("forbidden", 403);
        const ms = await membersOf(company.id);
        const target = b.action === "member_update" ? ms.find((m) => m.id === uuid(b.id)) : null;
        if (b.action === "member_update" && !target) return fail("not_found", 404);
        if (target?.role === "owner") return fail("owner_fixed", 409); // главного меняют только передачей
        const role = (b.role ?? target?.role) as Role;
        if (!ROLES.includes(role) || role === "owner") return fail("role");
        const deptId = role === "ceo" ? null : uuid(b.department_id ?? target?.department_id);
        if (role !== "ceo" && !deptId) return fail("department");
        if (deptId) {
          const d = await must(admin.from("departments").select("id").eq("id", deptId).eq("company_id", company.id).maybeSingle());
          if (!d) return fail("department");
        }
        const others = ms.filter((m) => m.id !== target?.id);
        if (role === "director" && others.some((m) => m.role === "director" && m.department_id === deptId)) {
          return fail("dept_has_director", 409); // в отделе один директор
        }
        if (role === "member" && !others.some((m) => m.role === "director" && m.department_id === deptId)) {
          return fail("dept_needs_director", 409); // исполнитель — только в отдел с директором
        }
        if (target?.role === "director" && (role !== "director" || deptId !== target.department_id) &&
            others.some((m) => m.role === "member" && m.department_id === target.department_id)) {
          return fail("director_has_people", 409); // сначала назначь нового директора
        }
        const seats = await liveSeats(company.payer_id);
        if (!seats) return fail("no_subscription", 402);
        const u = used([...others, { role } as Member]);
        if (u.directors > seats.directors) return fail("no_director_seats", 409);
        if (u.members > seats.members) return fail("no_member_seats", 409);
        const title = str(b.title ?? target?.title ?? "", 60) || null;
        if (target) {
          await must(admin.from("company_members").update({ role, department_id: deptId, title }).eq("id", target.id));
          await applyUser(target.user_id);
          return json({ ok: true });
        }
        const e = email(b.email);
        if (!e) return fail("email");
        if (ms.some((m) => m.email === e)) return fail("exists", 409);
        await must(admin.from("company_members").insert({ company_id: company.id, email: e, role, department_id: deptId, title }));
        return json({ ok: true });
      }
      case "member_remove": {
        if (!isOwner || !company) return fail("forbidden", 403);
        const ms = await membersOf(company.id);
        const t = ms.find((m) => m.id === uuid(b.id));
        if (!t) return fail("not_found", 404);
        if (t.role === "owner") return fail("owner_fixed", 409);
        if (t.role === "director" && ms.some((m) => m.role === "member" && m.department_id === t.department_id)) {
          return fail("director_has_people", 409);
        }
        await must(admin.from("company_members").delete().eq("id", t.id));
        await applyUser(t.user_id);
        return json({ ok: true });
      }
      case "leave": {
        if (!me) return fail("not_member", 404);
        if (me.role === "owner") return fail("owner_fixed", 409);
        if (me.role === "director" && company &&
            (await membersOf(company.id)).some((m) => m.role === "member" && m.department_id === me.department_id)) {
          return fail("director_has_people", 409);
        }
        await must(admin.from("company_members").delete().eq("id", me.id));
        await applyUser(uid);
        return json({ ok: true });
      }

      // ---------- передать роль главного (через 30 дней после регистрации) ----------
      case "transfer": {
        if (!isOwner || !company || !me) return fail("forbidden", 403);
        if (Date.now() - Date.parse(company.created_at) < TRANSFER_DAYS * 86400_000) return fail("too_early", 409);
        const ms = await membersOf(company.id);
        const t = ms.find((m) => m.id === uuid(b.member_id));
        if (!t || t.status !== "active" || !t.user_id || t.role === "owner") return fail("not_found", 404);
        if (t.role === "director" && ms.some((m) => m.role === "member" && m.department_id === t.department_id)) {
          return fail("director_has_people", 409); // сначала назначь отделу нового директора
        }
        if (t.role === "member") {
          const seats = await liveSeats(company.payer_id);
          if (!seats || used(ms).directors + 1 > seats.directors) return fail("no_director_seats", 409);
        }
        // Новый главный — без отдела; старый остаётся генеральным директором
        await must(admin.from("company_members").update({ role: "ceo", department_id: null }).eq("id", me.id));
        await must(admin.from("company_members").update({ role: "owner", department_id: null }).eq("id", t.id));
        await must(admin.from("companies").update({ owner_id: t.user_id, owner_changed_at: new Date().toISOString() }).eq("id", company.id));
        await applyUser(t.user_id);
        await applyUser(uid);
        return json({ ok: true });
      }

      // ---------- живая панель ----------
      case "panel": {
        if (!me || !company) return fail("not_member", 404);
        const ms = await membersOf(company.id);
        const depts = await must(admin.from("departments").select("id, name, kind").eq("company_id", company.id).order("created_at")) as
          { id: string; name: string; kind: string }[];
        const nm = await names(ms.map((m) => m.user_id).filter(Boolean) as string[]);
        const lead = LEADS.has(me.role);
        // Кого показываем в панели — по роли; по ним же считаем, кто на смене
        const seen = lead ? ms : me.role === "director"
          ? ms.filter((m) => m.department_id === me.department_id && (m.role === "member" || m.id === me.id))
          : [me];
        const pr = await presence(admin, company, seen.filter((m) => m.status === "active").map((m) => m.id));
        const person = (m: Member) => ({
          id: m.id, name: (m.user_id && nm[m.user_id]) || "", email: m.email, role: m.role, title: m.title,
          status: m.status, department_id: m.department_id, ...(pr[m.id] ?? {}),
        });
        // Директор видит только свой отдел, главный/генеральный — любой отдел
        let deptId: string | null = null;
        if (lead) deptId = uuid(b.department_id);
        else if (me.role === "director") deptId = me.department_id;
        if (deptId) {
          const d = depts.find((x) => x.id === deptId);
          if (!d) return fail("not_found", 404);
          return json({
            view: "department",
            department: d,
            director: ms.filter((m) => m.role === "director" && m.department_id === deptId).map(person)[0] ?? null,
            people: ms.filter((m) => m.role === "member" && m.department_id === deptId).map(person),
          });
        }
        if (lead) {
          return json({
            view: "company",
            leads: ms.filter((m) => LEADS.has(m.role)).map(person),
            departments: depts.map((d) => ({
              ...d,
              director: ms.filter((m) => m.role === "director" && m.department_id === d.id).map(person)[0] ?? null,
              people: ms.filter((m) => m.role === "member" && m.department_id === d.id).length,
              active: ms.filter((m) => m.role === "member" && m.department_id === d.id && m.status === "active").length,
              on_shift: ms.filter((m) => m.role === "member" && m.department_id === d.id && pr[m.id]?.on_shift).length,
              missing: ms.filter((m) => m.role === "member" && m.department_id === d.id && m.status === "active" && pr[m.id] && !pr[m.id].checked_today).length,
            })),
            // Список всех людей нужен главному для управления ролями
            all: isOwner ? ms.map(person) : undefined,
          });
        }
        // Исполнитель видит себя и своего директора
        return json({
          view: "self",
          me: person(me),
          department: depts.find((d) => d.id === me.department_id) ?? null,
          director: ms.filter((m) => m.role === "director" && m.department_id === me.department_id).map(person)[0] ?? null,
        });
      }
    }
    if (me && company) {
      const ctx = { admin, uid, me, company, b, members: () => membersOf(company.id) };
      const r = (await workAction(ctx)) ?? (await moneyAction(ctx)) ?? (await dataAction(ctx));
      if (r) return r;
    }
    return fail("action");
  } catch (e) {
    console.error("business", String(e).slice(0, 300));
    return fail("server", 500);
  }
}));
