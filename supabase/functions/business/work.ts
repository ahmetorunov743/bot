// Этап 4.2: проекты с локацией, отметки прихода/ухода, задачи.
// deno-lint-ignore-file no-explicit-any

export type Role = "owner" | "ceo" | "director" | "member";
export type Member = {
  id: string; company_id: string; user_id: string | null; email: string; role: Role;
  department_id: string | null; title: string | null; status: "invited" | "active"; joined_at: string | null;
};
export type Ctx = {
  admin: any;
  uid: string;
  me: Member;
  company: { id: string; rules: any };
  b: any;
  members: () => Promise<Member[]>;
};

const LEADS = new Set<Role>(["owner", "ceo"]);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const uuid = (v: unknown) => (typeof v === "string" && UUID_RE.test(v) ? v : null);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : null);
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (error: string, status = 400) => json({ error }, status);

async function must<T>(q: PromiseLike<{ data: T; error: any }>): Promise<T> {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}

// ---------- время компании ----------
export const tzOf = (company: { rules: any }) => {
  const tz = String(company.rules?.timezone ?? "Asia/Dubai");
  try {
    new Intl.DateTimeFormat("en", { timeZone: tz });
    return tz;
  } catch {
    return "Asia/Dubai";
  }
};
function offsetMin(tz: string, at: Date) {
  const v = new Intl.DateTimeFormat("en-US", { timeZone: tz, timeZoneName: "longOffset" })
    .formatToParts(at).find((p) => p.type === "timeZoneName")?.value ?? "GMT";
  const m = v.match(/GMT([+-])(\d{2}):?(\d{2})?/);
  return m ? (m[1] === "-" ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3] ?? 0)) : 0;
}
/** Дата YYYY-MM-DD в часовом поясе компании */
export const localDate = (tz: string, at = new Date()) =>
  new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" }).format(at);
/** Начало дня (UTC) для даты в поясе компании */
export const dayStart = (tz: string, date: string) => {
  const guess = new Date(`${date}T00:00:00Z`);
  return new Date(guess.getTime() - offsetMin(tz, guess) * 60_000);
};

// ---------- расстояние ----------
function distM(a: [number, number], b: [number, number]) {
  const R = 6371_000, rad = Math.PI / 180;
  const dLat = (b[0] - a[0]) * rad, dLng = (b[1] - a[1]) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dLng / 2) ** 2;
  return Math.round(2 * R * Math.asin(Math.sqrt(h)));
}
/** На месте ли человек: учитываем погрешность GPS, но не больше 50 м */
function onSite(p: { lat: number; lng: number; radius_m: number }, lat: number, lng: number, acc: number | null) {
  const d = distM([p.lat, p.lng], [lat, lng]);
  return { d, ok: d - Math.min(Math.max(acc ?? 0, 0), 50) <= p.radius_m };
}

/** Кого человек может видеть/вести: главный и генеральный — всех, директор — свой отдел, исполнитель — себя */
export function canManage(me: Member, t: Member) {
  if (t.id === me.id) return true;
  if (LEADS.has(me.role)) return true;
  return me.role === "director" && t.role === "member" && t.department_id === me.department_id;
}

async function visibleProjects(ctx: Ctx) {
  const all = await must(ctx.admin.from("biz_projects")
    .select("id, name, address, lat, lng, radius_m, department_id, active").eq("company_id", ctx.company.id).eq("active", true)
    .order("created_at")) as any[];
  if (LEADS.has(ctx.me.role)) return all;
  return all.filter((p) => !p.department_id || p.department_id === ctx.me.department_id);
}

/** Сводка по людям для живой панели: на смене ли, где, сколько минут сегодня, задачи на сегодня */
export async function presence(admin: any, company: { id: string; rules: any }, ids: string[]) {
  if (!ids.length) return {};
  const tz = tzOf(company);
  const today = localDate(tz);
  const from = dayStart(tz, today).toISOString();
  const [times, open, tasks, projects] = await Promise.all([
    must(admin.from("biz_time").select("member_id, check_in, check_out").in("member_id", ids).gte("check_in", from)),
    must(admin.from("biz_time").select("member_id, check_in, project_id").in("member_id", ids).is("check_out", null)),
    must(admin.from("biz_tasks").select("assignee_id, done_at").in("assignee_id", ids).lte("due", today).or(`done_at.is.null,done_at.gte.${from}`)),
    must(admin.from("biz_projects").select("id, name").eq("company_id", company.id)),
  ]) as any[][];
  const pname = Object.fromEntries(projects.map((p) => [p.id, p.name]));
  const out: Record<string, any> = {};
  for (const id of ids) out[id] = { on_shift: false, minutes_today: 0, checked_today: false, tasks_open: 0, tasks_done: 0 };
  const now = Date.now();
  for (const t of times) {
    const o = out[t.member_id];
    o.checked_today = true;
    o.minutes_today += Math.round(((t.check_out ? Date.parse(t.check_out) : now) - Date.parse(t.check_in)) / 60_000);
  }
  for (const t of open) {
    const o = out[t.member_id];
    o.on_shift = true;
    o.since = t.check_in;
    o.project = pname[t.project_id] ?? null;
    if (Date.parse(t.check_in) < Date.parse(from)) { // смена с прошлого дня — считаем с начала сегодняшнего
      o.minutes_today += Math.round((now - Date.parse(from)) / 60_000);
      o.checked_today = true;
    }
  }
  for (const t of tasks) {
    const o = out[t.assignee_id];
    if (t.done_at) o.tasks_done++;
    else o.tasks_open++;
  }
  return out;
}

export async function workAction(ctx: Ctx): Promise<Response | null> {
  const { admin, me, company, b } = ctx;
  const lead = LEADS.has(me.role);
  switch (b.action) {
    // ---------- проекты ----------
    case "projects":
      return json({ projects: await visibleProjects(ctx) });

    case "project_save": {
      if (!lead && me.role !== "director") return fail("forbidden", 403);
      const name = str(b.name, 80);
      const lat = num(b.lat), lng = num(b.lng);
      if (!name) return fail("name");
      if (lat === null || lng === null || Math.abs(lat) > 90 || Math.abs(lng) > 180) return fail("location");
      const radius = Math.min(2000, Math.max(30, Math.round(num(b.radius_m) ?? 150)));
      // Директор создаёт проекты только для своего отдела
      let dept = lead ? uuid(b.department_id) : me.department_id;
      if (dept) {
        const d = await must(admin.from("departments").select("id").eq("id", dept).eq("company_id", company.id).maybeSingle());
        if (!d) dept = null;
      }
      const row = { name, address: str(b.address, 200) || null, lat, lng, radius_m: radius, department_id: dept };
      const id = uuid(b.id);
      if (id) {
        const p = await must(admin.from("biz_projects").select("id, department_id").eq("id", id).eq("company_id", company.id).maybeSingle()) as any;
        if (!p || (!lead && p.department_id !== me.department_id)) return fail("not_found", 404);
        await must(admin.from("biz_projects").update(row).eq("id", id));
        return json({ ok: true, id });
      }
      const n = (await must(admin.from("biz_projects").select("id").eq("company_id", company.id).eq("active", true)) as unknown[]).length;
      if (n >= 200) return fail("too_many", 409);
      const p = await must(admin.from("biz_projects").insert({ ...row, company_id: company.id, created_by: ctx.uid }).select("id").single()) as any;
      return json({ ok: true, id: p.id });
    }

    case "project_archive": {
      if (!lead && me.role !== "director") return fail("forbidden", 403);
      const p = await must(admin.from("biz_projects").select("id, department_id").eq("id", uuid(b.id) ?? "").eq("company_id", company.id).maybeSingle()) as any;
      if (!p || (!lead && p.department_id !== me.department_id)) return fail("not_found", 404);
      await must(admin.from("biz_projects").update({ active: false }).eq("id", p.id));
      return json({ ok: true });
    }

    // ---------- отметки (каждый сам за себя) ----------
    case "shift": {
      const open = await must(admin.from("biz_time").select("id, check_in, project_id, biz_projects(name)")
        .eq("member_id", me.id).is("check_out", null).maybeSingle());
      return json({ open, projects: await visibleProjects(ctx) });
    }

    case "check_in": {
      const lat = num(b.lat), lng = num(b.lng);
      if (lat === null || lng === null) return fail("location");
      const p = (await visibleProjects(ctx)).find((x) => x.id === uuid(b.project_id));
      if (!p) return fail("not_found", 404);
      const s = onSite(p, lat, lng, num(b.accuracy));
      if (!s.ok) return json({ error: "not_on_site", distance_m: s.d, radius_m: p.radius_m }, 409);
      const { error } = await admin.from("biz_time").insert({
        company_id: company.id, member_id: me.id, project_id: p.id, in_lat: lat, in_lng: lng, in_dist_m: s.d,
      });
      if (error) return fail("already_on_shift", 409);
      return json({ ok: true });
    }

    case "check_out": {
      const lat = num(b.lat), lng = num(b.lng);
      if (lat === null || lng === null) return fail("location");
      const open = await must(admin.from("biz_time").select("id, project_id").eq("member_id", me.id).is("check_out", null).maybeSingle()) as any;
      if (!open) return fail("not_on_shift", 409);
      const p = open.project_id
        ? await must(admin.from("biz_projects").select("lat, lng, radius_m").eq("id", open.project_id).maybeSingle()) as any
        : null;
      let d: number | null = null;
      if (p) {
        const s = onSite(p, lat, lng, num(b.accuracy));
        if (!s.ok) return json({ error: "not_on_site", distance_m: s.d, radius_m: p.radius_m }, 409);
        d = s.d;
      }
      await must(admin.from("biz_time").update({ check_out: new Date().toISOString(), out_lat: lat, out_lng: lng, out_dist_m: d })
        .eq("id", open.id).is("check_out", null));
      return json({ ok: true });
    }

    // Директор закрывает забытую смену своего человека (например, ушёл и не отметился)
    case "shift_close": {
      const ms = await ctx.members();
      const t = ms.find((m) => m.id === uuid(b.member_id));
      if (!t || t.id === me.id || !canManage(me, t) || me.role === "member") return fail("forbidden", 403);
      const open = await must(admin.from("biz_time").select("id, check_in").eq("member_id", t.id).is("check_out", null).maybeSingle()) as any;
      if (!open) return fail("not_on_shift", 409);
      const at = b.at ? Date.parse(String(b.at)) : Date.now();
      if (!Number.isFinite(at) || at < Date.parse(open.check_in) || at > Date.now()) return fail("time");
      await must(admin.from("biz_time").update({ check_out: new Date(at).toISOString(), closed_by: ctx.uid }).eq("id", open.id));
      return json({ ok: true });
    }

    // ---------- задачи ----------
    case "tasks": {
      const ms = await ctx.members();
      const tz = tzOf(company);
      const today = localDate(tz);
      // Чьи задачи смотрим: свои; директор — своих людей; главный/генеральный — любого
      const who = uuid(b.member_id) ?? me.id;
      const t = ms.find((m) => m.id === who);
      if (!t || !canManage(me, t)) return fail("forbidden", 403);
      const period = ["day", "week", "month"].includes(b.period) ? b.period : "day";
      const rows = await must(admin.from("biz_tasks")
        .select("id, title, details, period, due, done_at, created_at, assignee_id, creator_id")
        .eq("assignee_id", who).eq("period", period)
        .gte("due", period === "day" ? today : localDate(tz, new Date(Date.now() - 31 * 86400_000)))
        .order("due").order("created_at").limit(200)) as any[];
      const overdue = period === "day"
        ? await must(admin.from("biz_tasks").select("id, title, details, period, due, done_at, created_at, assignee_id, creator_id")
          .eq("assignee_id", who).eq("period", "day").lt("due", today).is("done_at", null).order("due").limit(50)) as any[]
        : [];
      const names = Object.fromEntries(ms.map((m) => [m.id, m.email]));
      return json({ today, tasks: [...overdue, ...rows].map((r) => ({ ...r, creator: r.creator_id ? names[r.creator_id] ?? null : null })) });
    }

    case "task_save": {
      const ms = await ctx.members();
      const title = str(b.title, 200);
      if (!title) return fail("name");
      const id = uuid(b.id);
      const period = ["day", "week", "month"].includes(b.period) ? b.period : "day";
      const due = typeof b.due === "string" && /^\d{4}-\d{2}-\d{2}$/.test(b.due) ? b.due : localDate(tzOf(company));
      const row = { title, details: str(b.details, 2000) || null, period, due };
      if (id) {
        const t = await must(admin.from("biz_tasks").select("id, creator_id, assignee_id").eq("id", id).eq("company_id", company.id).maybeSingle()) as any;
        const a = ms.find((m) => m.id === t?.assignee_id);
        if (!t || (t.creator_id !== me.id && !(a && canManage(me, a) && a.id !== me.id))) return fail("forbidden", 403);
        await must(admin.from("biz_tasks").update(row).eq("id", id));
        return json({ ok: true, id });
      }
      const a = ms.find((m) => m.id === (uuid(b.assignee_id) ?? me.id));
      if (!a || a.status !== "active" || !canManage(me, a)) return fail("forbidden", 403);
      const t = await must(admin.from("biz_tasks").insert({ ...row, company_id: company.id, assignee_id: a.id, creator_id: me.id }).select("id").single()) as any;
      return json({ ok: true, id: t.id });
    }

    case "task_done":
    case "task_delete": {
      const ms = await ctx.members();
      const t = await must(admin.from("biz_tasks").select("id, creator_id, assignee_id").eq("id", uuid(b.id) ?? "").eq("company_id", company.id).maybeSingle()) as any;
      const a = ms.find((m) => m.id === t?.assignee_id);
      if (!t || !a || !canManage(me, a)) return fail("forbidden", 403);
      if (b.action === "task_delete") {
        // Удаляет тот, кто поставил, или руководитель исполнителя
        if (t.creator_id !== me.id && a.id === me.id) return fail("forbidden", 403);
        await must(admin.from("biz_tasks").delete().eq("id", t.id));
      } else {
        await must(admin.from("biz_tasks").update({ done_at: b.done === false ? null : new Date().toISOString() }).eq("id", t.id));
      }
      return json({ ok: true });
    }
  }
  return null;
}
