// Этап 4.3: заявки на МТО, ставки, правила учёта, зарплаты, отчёты (день и месяц).
// Деньги считает код, а не ИИ: одни и те же отметки всегда дают одну и ту же сумму.
// deno-lint-ignore-file no-explicit-any
import { type Ctx, dayStart, localDate, type Member, tzOf } from "./work.ts";

const LEADS = new Set(["owner", "ceo"]);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const uuid = (v: unknown) => (typeof v === "string" && UUID_RE.test(v) ? v : null);
const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (error: string, status = 400) => json({ error }, status);
async function must<T>(q: PromiseLike<{ data: T; error: any }>): Promise<T> {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}

// ---------- правила учёта: настраивает сама компания ----------
export type Rules = {
  timezone: string;
  currency: string;
  lunch_mode: "none" | "always" | "if_longer"; // вычитать обед: никогда / каждый рабочий день / если день длиннее after
  lunch_minutes: number;
  lunch_after_minutes: number;
  round_minutes: number; // округлять отработанное за день вниз до N минут (0 — не округлять)
  max_shift_hours: number; // забытая открытая смена считается не больше N часов
  day_min_minutes: number; // с какого времени день считается рабочим (для ставки в день)
  count_open: boolean; // учитывать ли ещё не закрытые смены
  local_scope: "leads" | "all"; // кто может спрашивать бота про данные в локальной папке
};
export const RULE_DEFAULTS: Rules = {
  timezone: "Asia/Dubai",
  currency: "AED",
  lunch_mode: "none",
  lunch_minutes: 60,
  lunch_after_minutes: 300,
  round_minutes: 0,
  max_shift_hours: 12,
  day_min_minutes: 60,
  count_open: true,
  local_scope: "leads",
};
const clampInt = (v: unknown, lo: number, hi: number, def: number) => {
  const n = typeof v === "number" ? Math.round(v) : Number.NaN;
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : def;
};
export function readRules(raw: any): Rules {
  const r = raw ?? {};
  let tz = typeof r.timezone === "string" ? r.timezone : RULE_DEFAULTS.timezone;
  try {
    new Intl.DateTimeFormat("en", { timeZone: tz });
  } catch {
    tz = RULE_DEFAULTS.timezone;
  }
  return {
    timezone: tz,
    currency: typeof r.currency === "string" && /^[A-Z]{3}$/.test(r.currency) ? r.currency : RULE_DEFAULTS.currency,
    lunch_mode: ["none", "always", "if_longer"].includes(r.lunch_mode) ? r.lunch_mode : RULE_DEFAULTS.lunch_mode,
    lunch_minutes: clampInt(r.lunch_minutes, 0, 240, RULE_DEFAULTS.lunch_minutes),
    lunch_after_minutes: clampInt(r.lunch_after_minutes, 0, 1440, RULE_DEFAULTS.lunch_after_minutes),
    round_minutes: [0, 5, 10, 15, 30, 60].includes(r.round_minutes) ? r.round_minutes : RULE_DEFAULTS.round_minutes,
    max_shift_hours: clampInt(r.max_shift_hours, 1, 24, RULE_DEFAULTS.max_shift_hours),
    day_min_minutes: clampInt(r.day_min_minutes, 0, 1440, RULE_DEFAULTS.day_min_minutes),
    count_open: typeof r.count_open === "boolean" ? r.count_open : RULE_DEFAULTS.count_open,
    local_scope: r.local_scope === "all" ? "all" : "leads",
  };
}

// ---------- кто есть кто ----------
type Dept = { id: string; name: string; kind: string };
async function depts(ctx: Ctx): Promise<Dept[]> {
  return await must(ctx.admin.from("departments").select("id, name, kind").eq("company_id", ctx.company.id)) as Dept[];
}
const inKind = (m: Member, ds: Dept[], kind: string) => ds.some((d) => d.id === m.department_id && d.kind === kind);
/** Одобряет заявки: директор исполнительного отдела (не генеральный) */
const isExecDirector = (m: Member, ds: Dept[]) => m.role === "director" && inKind(m, ds, "exec");
/** Склад: любой человек склада */
const isWarehouse = (m: Member, ds: Dept[]) => inKind(m, ds, "warehouse");
/** Бухгалтерия: любой человек бухгалтерии; главный тоже может */
const isAccounting = (m: Member, ds: Dept[]) => inKind(m, ds, "accounting") || m.role === "owner";
const isAccountingLead = (m: Member, ds: Dept[]) => (m.role === "director" && inKind(m, ds, "accounting")) || m.role === "owner";

/** Чью заявку может решать этот директор исполнительного: из своего отдела или из отделов, где нет своего исполнительного */
function canDecide(me: Member, r: any, ds: Dept[]) {
  if (!isExecDirector(me, ds)) return false;
  const kind = ds.find((d) => d.id === r.department_id)?.kind;
  return r.department_id === me.department_id || kind !== "exec";
}

// ---------- зарплата ----------
type Row = {
  member_id: string; name: string; email: string; role: string; department_id: string | null;
  days: number; minutes_raw: number; minutes_paid: number; open_shifts: number;
  hourly: number | null; daily: number | null; pay: number | null;
};

async function computePayroll(ctx: Ctx, people: Member[], from: Date, to: Date, rules: Rules, withPay: boolean): Promise<Row[]> {
  if (!people.length) return [];
  const ids = people.map((p) => p.id);
  const [times, rates, profs] = await Promise.all([
    must(ctx.admin.from("biz_time").select("member_id, check_in, check_out").in("member_id", ids)
      .gte("check_in", from.toISOString()).lt("check_in", to.toISOString())),
    withPay ? must(ctx.admin.from("biz_rates").select("member_id, hourly, daily").in("member_id", ids)) : Promise.resolve([]),
    must(ctx.admin.from("profiles").select("id, name").in("id", people.map((p) => p.user_id).filter(Boolean))),
  ]) as any[][];
  const rate = Object.fromEntries(rates.map((r) => [r.member_id, r]));
  const nm = Object.fromEntries(profs.map((p) => [p.id, p.name ?? ""]));
  const now = Date.now();
  const cap = rules.max_shift_hours * 60;
  // минуты по дням в поясе компании
  const perDay: Record<string, Record<string, number>> = {};
  const open: Record<string, number> = {};
  for (const t of times) {
    if (!t.check_out) {
      open[t.member_id] = (open[t.member_id] ?? 0) + 1;
      if (!rules.count_open) continue;
    }
    const end = t.check_out ? Date.parse(t.check_out) : now;
    const mins = Math.min(cap, Math.max(0, Math.round((end - Date.parse(t.check_in)) / 60_000)));
    const day = localDate(rules.timezone, new Date(t.check_in));
    (perDay[t.member_id] ??= {})[day] = (perDay[t.member_id][day] ?? 0) + mins;
  }
  return people.map((p) => {
    let raw = 0, paid = 0, days = 0;
    for (const m of Object.values(perDay[p.id] ?? {})) {
      raw += m;
      let d = m;
      if (rules.lunch_mode === "always" && d > 0) d -= rules.lunch_minutes;
      if (rules.lunch_mode === "if_longer" && d >= rules.lunch_after_minutes) d -= rules.lunch_minutes;
      d = Math.max(0, d);
      if (rules.round_minutes) d = Math.floor(d / rules.round_minutes) * rules.round_minutes;
      paid += d;
      if (d > 0 && d >= rules.day_min_minutes) days++;
    }
    const r = rate[p.id];
    const hourly = withPay && r?.hourly != null ? Number(r.hourly) : null;
    const daily = withPay && r?.daily != null ? Number(r.daily) : null;
    const pay = withPay && (hourly != null || daily != null)
      ? Math.round(((hourly ?? 0) * paid / 60 + (daily ?? 0) * days) * 100) / 100
      : null;
    return {
      member_id: p.id, name: (p.user_id && nm[p.user_id]) || "", email: p.email, role: p.role, department_id: p.department_id,
      days, minutes_raw: raw, minutes_paid: paid, open_shifts: open[p.id] ?? 0, hourly, daily, pay,
    };
  });
}

function monthRange(tz: string, month: string | null) {
  const m = month && /^\d{4}-(0[1-9]|1[0-2])$/.test(month) ? month : localDate(tz).slice(0, 7);
  const [y, mo] = m.split("-").map(Number);
  const next = mo === 12 ? `${y + 1}-01` : `${y}-${String(mo + 1).padStart(2, "0")}`;
  return { month: m, from: dayStart(tz, `${m}-01`), to: dayStart(tz, `${next}-01`) };
}

export async function moneyAction(ctx: Ctx): Promise<Response | null> {
  const { admin, me, company, b } = ctx;
  const lead = LEADS.has(me.role);
  switch (b.action) {
    // ---------- заявки на МТО ----------
    case "requests": {
      const ds = await depts(ctx);
      const rows = await must(admin.from("biz_requests")
        .select("id, author_id, department_id, project_id, items, needed_by, status, approver_id, decided_at, reject_reason, warehouse_note, delivered_at, created_at")
        .eq("company_id", company.id).order("created_at", { ascending: false }).limit(200)) as any[];
      const ms = await ctx.members();
      const byId = Object.fromEntries(ms.map((m) => [m.id, m]));
      const wh = isWarehouse(me, ds);
      const visible = rows.filter((r) =>
        r.author_id === me.id || lead || canDecide(me, r, ds) ||
        (wh && ["approved", "purchasing", "delivered"].includes(r.status))
      );
      const profs = await must(admin.from("profiles").select("id, name")
        .in("id", [...new Set(visible.map((r) => byId[r.author_id]?.user_id).filter(Boolean))])) as any[];
      const nm = Object.fromEntries(profs.map((p) => [p.id, p.name ?? ""]));
      return json({
        requests: visible.map((r) => {
          const a = byId[r.author_id];
          return {
            ...r,
            author: a ? ((a.user_id && nm[a.user_id]) || a.email) : "",
            mine: r.author_id === me.id,
            can_decide: r.status === "pending" && canDecide(me, r, ds) && r.author_id !== me.id,
            can_progress: wh && ["approved", "purchasing"].includes(r.status),
          };
        }),
        approver: ds.some((d) => d.kind === "exec") && ms.some((m) => isExecDirector(m, ds)),
      });
    }
    case "request_create": {
      const items = str(b.items, 2000);
      if (!items) return fail("items");
      const needed = typeof b.needed_by === "string" && /^\d{4}-\d{2}-\d{2}$/.test(b.needed_by) ? b.needed_by : null;
      const pid = uuid(b.project_id);
      if (pid) {
        const p = await must(admin.from("biz_projects").select("id").eq("id", pid).eq("company_id", company.id).maybeSingle());
        if (!p) return fail("project");
      }
      const recent = await must(admin.from("biz_requests").select("id").eq("author_id", me.id)
        .gte("created_at", new Date(Date.now() - 3600_000).toISOString())) as unknown[];
      if (recent.length >= 30) return fail("too_many", 429);
      await must(admin.from("biz_requests").insert({
        company_id: company.id, author_id: me.id, department_id: me.department_id, project_id: pid, items, needed_by: needed,
      }));
      return json({ ok: true });
    }
    case "request_cancel":
    case "request_decide":
    case "request_progress": {
      const id = uuid(b.id);
      const r = id ? await must(admin.from("biz_requests").select("*").eq("id", id).eq("company_id", company.id).maybeSingle()) as any : null;
      if (!r) return fail("not_found", 404);
      const now = new Date().toISOString();
      if (b.action === "request_cancel") {
        if (r.author_id !== me.id || r.status !== "pending") return fail("forbidden", 403);
        await must(admin.from("biz_requests").update({ status: "cancelled", updated_at: now }).eq("id", id));
        return json({ ok: true });
      }
      const ds = await depts(ctx);
      if (b.action === "request_decide") {
        if (r.status !== "pending" || r.author_id === me.id || !canDecide(me, r, ds)) return fail("forbidden", 403);
        const ok = b.approve === true;
        await must(admin.from("biz_requests").update({
          status: ok ? "approved" : "rejected", approver_id: me.id, decided_at: now,
          reject_reason: ok ? null : (str(b.reason, 500) || null), updated_at: now,
        }).eq("id", id));
        return json({ ok: true });
      }
      // склад: закупаем → передали
      const next = b.status === "purchasing" || b.status === "delivered" ? b.status : null;
      if (!next || !isWarehouse(me, ds)) return fail("forbidden", 403);
      if (!(r.status === "approved" || (r.status === "purchasing" && next === "delivered"))) return fail("status", 409);
      await must(admin.from("biz_requests").update({
        status: next, warehouse_id: me.id, warehouse_note: str(b.note, 500) || r.warehouse_note,
        delivered_at: next === "delivered" ? now : null, updated_at: now,
      }).eq("id", id));
      return json({ ok: true });
    }

    // ---------- правила учёта ----------
    case "rules": {
      const ds = await depts(ctx);
      return json({ rules: readRules(company.rules), can_edit: isAccountingLead(me, ds) });
    }
    case "rules_save": {
      const ds = await depts(ctx);
      if (!isAccountingLead(me, ds)) return fail("forbidden", 403);
      const cur = readRules(company.rules);
      // local_scope (доступ к папке компании) меняет только главный — через data_save
      const rules = readRules({ ...cur, ...(typeof b.rules === "object" && b.rules ? b.rules : {}), local_scope: cur.local_scope });
      await must(admin.from("companies").update({ rules }).eq("id", company.id));
      return json({ ok: true, rules });
    }

    // ---------- ставки (бухгалтерия) ----------
    case "rates": {
      const ds = await depts(ctx);
      if (!isAccounting(me, ds) && !lead) return fail("forbidden", 403);
      const ms = (await ctx.members()).filter((m) => m.status === "active");
      const rates = await must(admin.from("biz_rates").select("member_id, hourly, daily").eq("company_id", company.id)) as any[];
      const profs = await must(admin.from("profiles").select("id, name").in("id", ms.map((m) => m.user_id).filter(Boolean))) as any[];
      const nm = Object.fromEntries(profs.map((p) => [p.id, p.name ?? ""]));
      const rt = Object.fromEntries(rates.map((r) => [r.member_id, r]));
      return json({
        can_edit: isAccounting(me, ds),
        currency: readRules(company.rules).currency,
        people: ms.map((m) => ({
          member_id: m.id, name: (m.user_id && nm[m.user_id]) || "", email: m.email, role: m.role, department_id: m.department_id,
          hourly: rt[m.id]?.hourly != null ? Number(rt[m.id].hourly) : null,
          daily: rt[m.id]?.daily != null ? Number(rt[m.id].daily) : null,
        })),
      });
    }
    case "rate_save": {
      const ds = await depts(ctx);
      if (!isAccounting(me, ds)) return fail("forbidden", 403);
      const t = (await ctx.members()).find((m) => m.id === uuid(b.member_id));
      if (!t) return fail("not_found", 404);
      const money = (v: unknown, hi: number) =>
        v === null || v === "" || v === undefined ? null : (typeof v === "number" && v >= 0 && v <= hi ? Math.round(v * 100) / 100 : Number.NaN);
      const hourly = money(b.hourly, 100000), daily = money(b.daily, 1000000);
      if (Number.isNaN(hourly) || Number.isNaN(daily)) return fail("rate");
      await must(admin.from("biz_rates").upsert({
        member_id: t.id, company_id: company.id, hourly, daily, updated_by: ctx.uid, updated_at: new Date().toISOString(),
      }));
      return json({ ok: true });
    }

    // ---------- зарплата за месяц (главный отчёт) ----------
    case "payroll": {
      const ds = await depts(ctx);
      const rules = readRules(company.rules);
      const { month, from, to } = monthRange(rules.timezone, typeof b.month === "string" ? b.month : null);
      const ms = (await ctx.members()).filter((m) => m.status === "active");
      const acc = isAccounting(me, ds);
      // Видимость: бухгалтерия, главный и генеральный — все с деньгами; директор — свой отдел без денег; исполнитель — только себя
      let people: Member[];
      let withPay: boolean;
      if (acc || lead) {
        people = ms;
        withPay = true;
      } else if (me.role === "director") {
        people = ms.filter((m) => m.id === me.id || (m.role === "member" && m.department_id === me.department_id));
        withPay = false;
      } else {
        people = ms.filter((m) => m.id === me.id);
        withPay = true;
      }
      const deptId = uuid(b.department_id);
      if (deptId) people = people.filter((m) => m.department_id === deptId);
      const rows = await computePayroll(ctx, people, from, to, rules, withPay);
      // свою зарплату исполнитель видит, чужую — нет (директор видит часы своих людей без денег)
      if (!(acc || lead) && me.role === "director") {
        for (const r of rows) if (r.member_id === me.id) Object.assign(r, { hourly: null, daily: null, pay: null });
      }
      const total = rows.reduce((s, r) => s + (r.pay ?? 0), 0);
      return json({
        month, rules, rows, departments: ds,
        total: withPay ? Math.round(total * 100) / 100 : null,
        missing_rates: withPay ? rows.filter((r) => r.hourly == null && r.daily == null).length : 0,
      });
    }

    // ---------- короткий отчёт за день ----------
    case "report_day": {
      const ds = await depts(ctx);
      const rules = readRules(company.rules);
      const date = typeof b.date === "string" && /^\d{4}-\d{2}-\d{2}$/.test(b.date) ? b.date : localDate(rules.timezone);
      const from = dayStart(rules.timezone, date);
      const to = new Date(from.getTime() + 86400_000);
      const ms = (await ctx.members()).filter((m) => m.status === "active");
      const acc = isAccounting(me, ds);
      let scope = lead || acc ? ms : me.role === "director"
        ? ms.filter((m) => m.id === me.id || (m.role === "member" && m.department_id === me.department_id))
        : ms.filter((m) => m.id === me.id);
      const deptId = uuid(b.department_id);
      if (deptId) scope = scope.filter((m) => m.department_id === deptId);
      const ids = scope.map((m) => m.id);
      const [rows, tasks, reqs] = await Promise.all([
        computePayroll(ctx, scope, from, to, rules, false),
        ids.length
          ? must(admin.from("biz_tasks").select("assignee_id, done_at").in("assignee_id", ids).eq("due", date)) as Promise<any[]>
          : Promise.resolve([]),
        ids.length
          ? must(admin.from("biz_requests").select("author_id, status").in("author_id", ids)
            .gte("created_at", from.toISOString()).lt("created_at", to.toISOString())) as Promise<any[]>
          : Promise.resolve([]),
      ]);
      const byDept = (id: string | null) => {
        const rs = rows.filter((r) => r.department_id === id);
        const mids = new Set(rs.map((r) => r.member_id));
        const ts = tasks.filter((t) => mids.has(t.assignee_id));
        return {
          people: rs.length,
          worked: rs.filter((r) => r.minutes_raw > 0).length,
          absent: rs.filter((r) => r.minutes_raw === 0 && r.role === "member").map((r) => r.name || r.email),
          minutes: rs.reduce((s, r) => s + r.minutes_paid, 0),
          tasks_done: ts.filter((t) => t.done_at).length,
          tasks_total: ts.length,
          requests: reqs.filter((q) => mids.has(q.author_id)).length,
        };
      };
      const used = [...new Set(rows.map((r) => r.department_id))];
      return json({
        date,
        departments: used.map((id) => ({ id, name: ds.find((d) => d.id === id)?.name ?? null, ...byDept(id) })),
      });
    }
  }
  return null;
}
