// Подписки Кореша. Один и тот же файл лежит в chat, voice-token, tts и admin — меняй везде одинаково.
// Free — дневные лимиты сообщений (как было). Plus ($5) и Pro ($20) — месячный запас токенов,
// общий на всё: переписку, файлы, звонки и озвучку. Звонок и озвучка дороже текста.

export type Plan = "free" | "plus" | "pro";

const num = (name: string, def: number) => {
  const v = Number(Deno.env.get(name) ?? "");
  return Number.isFinite(v) && v > 0 ? v : def;
};

export const MONTH_TOKENS: Record<Plan, number> = {
  free: 0, // у бесплатного — дневные лимиты сообщений, а не токены
  plus: num("PLUS_MONTH_TOKENS", 1_000_000),
  pro: num("PRO_MONTH_TOKENS", 6_000_000),
};
// Минута звонка ≈ столько токенов (живой голос в разы дороже текста)
export const VOICE_TOKENS_PER_MIN = num("VOICE_TOKENS_PER_MIN", 10_000);
// Один кусок озвучки (~600 символов)
export const TTS_TOKENS_PER_CHUNK = num("TTS_TOKENS_PER_CHUNK", 3_000);

// Подписка действует, пока не вышел срок (plan_until пустой = бессрочно, ставится вручную).
// Бизнес (директор/исполнитель) пока работает по лимитам Pro — свои бюджеты появятся на этапе 2.
// launch = «режим запуска»: у всех минимум Plus.
// deno-lint-ignore no-explicit-any
export function planOf(p: any, launch = false): Plan {
  if (!p || p.banned) return "free";
  const until = p.plan_until ? Date.parse(p.plan_until) : NaN;
  const active = !p.plan_until || (Number.isFinite(until) && until > Date.now());
  if (active && (p.plan === "plus" || p.plan === "pro")) return p.plan;
  if (active && (p.plan === "business_director" || p.plan === "business_member")) return "pro";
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

/** Тариф с учётом режима запуска */
// deno-lint-ignore no-explicit-any
export async function effectivePlan(admin: any, p: any): Promise<Plan> {
  return planOf(p, await launchMode(admin));
}

// Умные модели дороже: их токены считаем с множителем
export function modelWeight(model: string): number {
  if (model.includes("opus")) return 5;
  if (model.includes("sonnet")) return 3;
  return 1;
}

// deno-lint-ignore no-explicit-any
export async function monthUsed(admin: any, userId: string): Promise<number> {
  const month = new Date().toISOString().slice(0, 8) + "01";
  const { data } = await admin.from("plan_usage").select("tokens").eq("user_id", userId).eq("month", month).maybeSingle();
  return Number(data?.tokens ?? 0);
}

// deno-lint-ignore no-explicit-any
export async function charge(admin: any, userId: string, tokens: number, voiceSeconds = 0): Promise<void> {
  const { error } = await admin.rpc("bump_tokens", {
    p_user: userId,
    p_tokens: Math.round(tokens),
    p_voice: Math.round(voiceSeconds),
  });
  if (error) console.error("bump_tokens", error.message);
}

export const LIMIT_REPLY =
  "Брат, месячный запас токенов по подписке кончился 😅 Он обновится 1-го числа. Глянь расход в Настройки → Подписка.";

// ---------- Поиск в интернете и картинки: суточные лимиты по тарифу ----------
export type Feature = "search" | "image" | "doc";
export const FEATURE_DAILY: Record<Feature, Record<Plan, number>> = {
  search: { free: num("SEARCH_DAILY_FREE", 15), plus: num("SEARCH_DAILY_PLUS", 100), pro: num("SEARCH_DAILY_PRO", 300) },
  image: { free: num("IMAGE_DAILY_FREE", 3), plus: num("IMAGE_DAILY_PLUS", 20), pro: num("IMAGE_DAILY_PRO", 50) },
  doc: { free: num("DOC_DAILY_FREE", 2), plus: num("DOC_DAILY_PLUS", 15), pro: num("DOC_DAILY_PRO", 40) },
};
// Предохранитель кошелька на весь сервис в сутки
export const FEATURE_GLOBAL: Record<Feature, number> = {
  search: num("SEARCH_DAILY_GLOBAL", 2000),
  image: num("IMAGE_DAILY_GLOBAL", 300),
  doc: num("DOC_DAILY_GLOBAL", 300),
};
// Сколько «токенов» месячного запаса съедает одна штука у платных
export const FEATURE_TOKENS: Record<Feature, number> = {
  search: num("SEARCH_TOKENS", 2_000),
  image: num("IMAGE_TOKENS", 20_000),
  doc: num("DOC_TOKENS", 30_000), // плюс реальные токены модели
};

/** Списывает одну штуку из суточного лимита. null — можно, строка — причина отказа. */
// deno-lint-ignore no-explicit-any
export async function useFeature(admin: any, userId: string, plan: Plan, f: Feature): Promise<string | null> {
  const { data, error } = await admin.rpc("bump_feature", { p_user: userId, p_feature: f }).single();
  if (error || !data) {
    console.error("bump_feature", error?.message);
    return "счётчик недоступен, попробуй позже";
  }
  if (data.global_count > FEATURE_GLOBAL[f]) return "на сегодня этот инструмент перегружен у всего сервиса";
  if (data.user_count > FEATURE_DAILY[f][plan]) {
    return `лимит на сегодня исчерпан (${FEATURE_DAILY[f][plan]} в день на тарифе ${plan === "free" ? "Free" : plan === "plus" ? "Plus" : "Pro"})`;
  }
  return null;
}
