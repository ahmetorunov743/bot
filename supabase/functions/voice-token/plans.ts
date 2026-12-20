// Тарифы Kimaro. Один и тот же файл лежит в chat, voice-token, tts и admin — меняй везде одинаково.
// Лимиты — внутренний бюджет в долларах себестоимости на месяц, поделённый на порции (~4,5 ч).
// Все цифры — в app_config.plans (правятся без кода). Ни юзеру, ни боту они не показываются.

export type Plan = "free" | "plus" | "pro" | "business_director" | "business_member";
/** Уровень возможностей (модели, инструменты). Бизнес пока работает с возможностями Pro. */
export type Tier = "free" | "plus" | "pro";
export const tierOf = (p: Plan): Tier => (p === "business_director" || p === "business_member" ? "pro" : p);
export const isPaid = (p: Plan) => p !== "free";

type PlanCfg = { budget_usd: number; images: number; storage_mb: number };
type Price = { in: number; out: number; cache_read?: number; cache_write?: number };
export type Config = {
  window_hours: number;
  window_share: number;
  max_file_mb: number;
  plans: Record<Plan, PlanCfg>;
  prices_per_mtok: Record<string, Price>;
  unit_usd: { image: number; search: number; tts_chunk: number; voice_min: number };
};

// Запасные значения, если конфиг в базе не прочитался
const DEFAULTS: Config = {
  window_hours: 4.5,
  window_share: 0.1,
  max_file_mb: 50,
  plans: {
    free: { budget_usd: 1, images: 10, storage_mb: 30 },
    plus: { budget_usd: 4, images: 40, storage_mb: 200 },
    pro: { budget_usd: 12, images: 100, storage_mb: 700 },
    business_director: { budget_usd: 20, images: 100, storage_mb: 1024 },
    business_member: { budget_usd: 9, images: 50, storage_mb: 500 },
  },
  prices_per_mtok: {
    "claude-haiku-5-5": { in: 0.1, out: 0.5, cache_read: 0.01, cache_write: 0.125 },
    "claude-sonnet-5-5": { in: 2, out: 10, cache_read: 0.1, cache_write: 2.5 },
    "claude-opus-5-5": { in: 4, out: 20, cache_read: 0.2, cache_write: 5 },
  },
  unit_usd: { image: 0.04, search: 0.01, tts_chunk: 0.01, voice_min: 0.025 },
};

let cfgCache: { value: Config; until: number } | null = null;
let cfg: Config = DEFAULTS;
// deno-lint-ignore no-explicit-any
export async function loadConfig(admin: any): Promise<Config> {
  if (cfgCache && cfgCache.until > Date.now()) return cfgCache.value;
  const { data } = await admin.from("app_config").select("value").eq("key", "plans").maybeSingle();
  // deno-lint-ignore no-explicit-any
  const v: any = data?.value ?? {};
  cfg = {
    ...DEFAULTS,
    ...v,
    plans: { ...DEFAULTS.plans, ...(v.plans ?? {}) },
    prices_per_mtok: { ...DEFAULTS.prices_per_mtok, ...(v.prices_per_mtok ?? {}) },
    unit_usd: { ...DEFAULTS.unit_usd, ...(v.unit_usd ?? {}) },
  };
  cfgCache = { value: cfg, until: Date.now() + 60_000 };
  return cfg;
}
export const config = () => cfg;

// Подписка действует, пока не вышел срок (plan_until пустой = бессрочно, ставится вручную).
// launch = «режим запуска»: у всех минимум Plus.
// deno-lint-ignore no-explicit-any
export function planOf(p: any, launch = false): Plan {
  if (!p || p.banned) return "free";
  const until = p.plan_until ? Date.parse(p.plan_until) : NaN;
  const active = !p.plan_until || (Number.isFinite(until) && until > Date.now());
  if (active && ["plus", "pro", "business_director", "business_member"].includes(p.plan)) return p.plan;
  if (p.is_premium) return "pro"; // старый ручной премиум
  return launch ? "plus" : "free";
}

// Флаг «режим запуска» из app_config (кэш на минуту, чтобы не дёргать базу на каждое сообщение)
let launchCache: { value: boolean; until: number } | null = null;
// deno-lint-ignore no-explicit-any
export async function launchMode(admin: any): Promise<boolean> {
  if (launchCache && launchCache.until > Date.now()) return launchCache.value;
  const { data } = await admin.from("app_config").select("value").eq("key", "launch_mode").maybeSingle();
  const value = data?.value === true;
  launchCache = { value, until: Date.now() + 60_000 };
  return value;
}

/** Тариф с учётом режима запуска (заодно подтягивает конфиг цен) */
// deno-lint-ignore no-explicit-any
export async function effectivePlan(admin: any, p: any): Promise<Plan> {
  const [launch] = await Promise.all([launchMode(admin), loadConfig(admin)]);
  return planOf(p, launch);
}

// ---------- Цена запроса ----------
// Считаем в микродолларах (µ$): 1 $ = 1 000 000 µ$, чтобы не терять копейки на дешёвых моделях.
export const MICRO = 1_000_000;

function priceFor(model: string): Price {
  const table = cfg.prices_per_mtok;
  if (table[model]) return table[model];
  const key = Object.keys(table).find((k) => model.startsWith(k) || model.includes(k));
  if (key) return table[key];
  if (model.includes("opus")) return table["claude-opus-5-5"] ?? DEFAULTS.prices_per_mtok["claude-opus-5-5"];
  if (model.includes("haiku")) return table["claude-haiku-5-5"] ?? DEFAULTS.prices_per_mtok["claude-haiku-5-5"];
  return table["claude-sonnet-5-5"] ?? DEFAULTS.prices_per_mtok["claude-sonnet-5-5"]; // неизвестное — как Sonnet
}

/** µ$ за ответ Claude по usage из API (цена за миллион токенов = µ$ за токен) */
// deno-lint-ignore no-explicit-any
export function claudeMicro(model: string, u: any): number {
  const p = priceFor(model);
  const n = (x: unknown) => Number(x ?? 0) || 0;
  return n(u?.input_tokens) * p.in + n(u?.output_tokens) * p.out +
    n(u?.cache_read_input_tokens) * (p.cache_read ?? p.in * 0.1) +
    n(u?.cache_creation_input_tokens) * (p.cache_write ?? p.in * 1.25);
}

/** µ$ за штучную операцию (картинка, поиск, кусок озвучки, минута звонка) */
export const unitMicro = (k: keyof Config["unit_usd"], n = 1) => Math.round((cfg.unit_usd[k] ?? 0) * MICRO * n);

// ---------- Бюджет ----------
export type Budget = { ok: true } | { ok: false; reason: "month" | "window"; ends: string | null };

// deno-lint-ignore no-explicit-any
async function status(admin: any, userId: string) {
  const { data, error } = await admin.rpc("budget_status", { p_user: userId, p_window_hours: cfg.window_hours }).single();
  if (error) throw new Error("budget_status: " + error.message);
  return {
    month: Number(data?.month_spent ?? 0),
    window: Number(data?.window_spent ?? 0),
    ends: (data?.window_ends as string | null) ?? null,
    images: Number(data?.images ?? 0),
  };
}

/** Можно ли сейчас тратить. extraUsd — сколько точно спишется (звонок, кусок озвучки). */
// deno-lint-ignore no-explicit-any
export async function checkBudget(admin: any, userId: string, plan: Plan, extraUsd = 0): Promise<Budget> {
  const budget = cfg.plans[plan]?.budget_usd ?? DEFAULTS.plans.free.budget_usd;
  const s = await status(admin, userId);
  if (s.month + extraUsd > budget) return { ok: false, reason: "month", ends: null };
  if (s.window + extraUsd > budget * cfg.window_share) return { ok: false, reason: "window", ends: s.ends };
  return { ok: true };
}

/** Осталось ли картинок в этом месяце */
// deno-lint-ignore no-explicit-any
export async function imagesLeft(admin: any, userId: string, plan: Plan): Promise<boolean> {
  const s = await status(admin, userId);
  return s.images < (cfg.plans[plan]?.images ?? 0);
}

export type Spend = { kind: string; micro: number; model?: string | null; tin?: number; tout?: number; images?: number };
/** Списывает и пишет в журнал (модель, токены, цена, тариф) */
// deno-lint-ignore no-explicit-any
export async function spend(admin: any, userId: string, plan: Plan, s: Spend): Promise<void> {
  const { error } = await admin.rpc("budget_spend", {
    p_user: userId,
    p_cost: Math.max(0, s.micro) / MICRO,
    p_window_hours: cfg.window_hours,
    p_plan: plan,
    p_kind: s.kind,
    p_model: s.model ?? null,
    p_in: Math.round(s.tin ?? 0),
    p_out: Math.round(s.tout ?? 0),
    p_images: s.images ?? 0,
  });
  if (error) console.error("budget_spend", error.message);
}

// Текст для юзера — без цифр. Подробности — на странице тарифов.
export function limitReply(b: Budget): string {
  if (b.ok) return "";
  if (b.reason === "month") {
    return "Брат, запас по твоему тарифу на этот месяц закончился 😅 Он обновится 1-го числа. Тарифы — в Настройки → Подписка.";
  }
  return "Брат, на сейчас лимит всё 😅 Скоро обновится — загляни через пару часов. Больше лимита — в Настройки → Подписка.";
}
export const limitError = (b: Budget) => (b.ok ? null : b.reason === "month" ? "month_limit" : "window_limit");

// ---------- Поиск и документы: суточные штуки; картинки — штук в месяц по тарифу ----------
const num = (name: string, def: number) => {
  const v = Number(Deno.env.get(name) ?? "");
  return Number.isFinite(v) && v > 0 ? v : def;
};
export type Feature = "search" | "image" | "doc";
const DAILY: Record<"search" | "doc", Record<Tier, number>> = {
  search: { free: num("SEARCH_DAILY_FREE", 15), plus: num("SEARCH_DAILY_PLUS", 100), pro: num("SEARCH_DAILY_PRO", 300) },
  doc: { free: num("DOC_DAILY_FREE", 2), plus: num("DOC_DAILY_PLUS", 15), pro: num("DOC_DAILY_PRO", 40) },
};
// Предохранитель кошелька на весь сервис в сутки
const GLOBAL: Record<Feature, number> = {
  search: num("SEARCH_DAILY_GLOBAL", 2000),
  image: num("IMAGE_DAILY_GLOBAL", 300),
  doc: num("DOC_DAILY_GLOBAL", 300),
};

/** Списывает одну штуку из лимита. null — можно, строка — причина отказа (для модели, без цифр). */
// deno-lint-ignore no-explicit-any
export async function useFeature(admin: any, userId: string, plan: Plan, f: Feature): Promise<string | null> {
  const b = await checkBudget(admin, userId, plan).catch(() => null);
  if (!b) return "счётчик недоступен, попробуй позже";
  if (!b.ok) return "лимит тарифа на сейчас исчерпан";
  if (f === "image" && !(await imagesLeft(admin, userId, plan).catch(() => false))) {
    return "картинки по тарифу на этот месяц закончились";
  }
  const { data, error } = await admin.rpc("bump_feature", { p_user: userId, p_feature: f }).single();
  if (error || !data) {
    console.error("bump_feature", error?.message);
    return "счётчик недоступен, попробуй позже";
  }
  if (data.global_count > GLOBAL[f]) return "на сегодня этот инструмент перегружен у всего сервиса";
  if (f !== "image" && data.user_count > DAILY[f][tierOf(plan)]) return "лимит на сегодня исчерпан";
  return null;
}
