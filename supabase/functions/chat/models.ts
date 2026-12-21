// Модели по тарифам (ТЗ, этап 3). ID проверены по каталогу OpenRouter 2026-12-21.
// "claude" — через API Anthropic напрямую, "or" — через OpenRouter. Цена OpenRouter приходит в usage.cost.
import type { Plan } from "./plans.ts";

export type ModelOpt = { key: string; via: "claude" | "or"; id: string };

// Нет ключа Anthropic — Claude идёт через OpenRouter (тот же Claude, оплата с баланса OpenRouter)
const HAS_CLAUDE_KEY = Boolean(Deno.env.get("ANTHROPIC_API_KEY"));
const claude = (key: string, id: string, orId: string): ModelOpt =>
  HAS_CLAUDE_KEY ? { key, via: "claude", id } : { key, via: "or", id: orId };

export const MODELS: Record<string, ModelOpt> = {
  nemo: { key: "nemo", via: "or", id: "mistralai/mistral-nemo" },
  mini: { key: "mini", via: "or", id: "openai/gpt-4o-mini" },
  nemotron: { key: "nemotron", via: "or", id: "nvidia/nemotron-3-ultra-550b-a55b" },
  nova: { key: "nova", via: "or", id: "amazon/nova-2-lite-v1" },
  sonnet: claude("sonnet", "claude-sonnet-5-5", "anthropic/claude-sonnet-5.5"),
  opus: claude("opus", "claude-opus-5-5", "anthropic/claude-opus-5.5"),
};

/** Что доступно тарифу; первая — по умолчанию (самая выгодная) */
export const PLAN_MODELS: Record<Plan, string[]> = {
  free: ["nemo"],
  plus: ["mini", "sonnet"],
  pro: ["nemotron", "sonnet", "opus"],
  business_director: ["nova", "opus"],
  business_member: ["nemotron"],
};

/** Модель для ответа: выбор юзера, если он разрешён тарифу, иначе по умолчанию */
export function pickModel(plan: Plan, pref: string | null | undefined): ModelOpt {
  const list = PLAN_MODELS[plan] ?? PLAN_MODELS.free;
  return MODELS[pref && list.includes(pref) ? pref : list[0]];
}

/** Фото и PDF разбирает только Claude: платным — Sonnet, бесплатным — Haiku. Он же запасной, если OpenRouter упал. */
export const claudeFallback = (plan: Plan) => (plan === "free" ? "claude-haiku-5-5" : "claude-sonnet-5-5");
