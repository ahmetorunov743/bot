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

// Подписка действует, пока не вышел срок (plan_until пустой = бессрочно, ставится вручную)
// deno-lint-ignore no-explicit-any
export function planOf(p: any): Plan {
  if (!p || p.banned) return "free";
  const until = p.plan_until ? Date.parse(p.plan_until) : NaN;
  const active = !p.plan_until || (Number.isFinite(until) && until > Date.now());
  if (active && (p.plan === "plus" || p.plan === "pro")) return p.plan;
  if (p.is_premium) return "pro"; // старый ручной премиум
  return "free";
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
