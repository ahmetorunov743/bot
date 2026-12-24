// OpenRouter: один ключ и один баланс на кучу моделей (GPT, Grok, DeepSeek, Amazon Nova, NVIDIA, Qwen, Kimi).
// Ключ только в секретах Supabase: OPENROUTER_API_KEY. Юзер выбирает не id модели, а «семейство» из белого списка —
// конкретную свежую модель сервер подбирает сам по каталогу OpenRouter (каталог публичный, кэшируем на час).

export const OR_KEY = Deno.env.get("OPENROUTER_API_KEY") ?? "";
// Сколько наших «токенов подписки» списывать за $1 реальной стоимости (1 ед. ≈ $0.000001, как у Claude-весов)

type Family = { label: string; re: RegExp; fallback: string[] };
// Порядок в fallback — запасные id, если каталог не загрузился. Ручная правка: секрет OPENROUTER_MODEL_<КЛЮЧ>.
export const FAMILIES: Record<string, Family> = {
  gpt: { label: "GPT", re: /^openai\/gpt-5(\.\d+)?$/, fallback: ["openai/gpt-5"] },
  grok: { label: "Grok", re: /^x-ai\/grok-4(\.\d+)?$/, fallback: ["x-ai/grok-4"] },
  deepseek: { label: "DeepSeek", re: /^deepseek\/deepseek-(chat-)?v3(\.\d+)?$/, fallback: ["deepseek/deepseek-chat-v3.1", "deepseek/deepseek-chat"] },
  nova: { label: "Amazon Nova", re: /^amazon\/nova-(premier|pro|2-pro)(-v\d+)?$/, fallback: ["amazon/nova-premier-v1", "amazon/nova-pro-v1"] },
  nemotron: { label: "NVIDIA Nemotron", re: /^nvidia\/.*nemotron.*(super|ultra)/, fallback: ["nvidia/llama-3.3-nemotron-super-49b-v1.5"] },
  qwen: { label: "Qwen", re: /^qwen\/qwen3(\.\d+)?-max$/, fallback: ["qwen/qwen3-max"] },
  kimi: { label: "Kimi", re: /^moonshotai\/kimi-k2(\.\d+)?$/, fallback: ["moonshotai/kimi-k2"] },
};

export const isOrChoice = (pref: string | null | undefined) =>
  Boolean(OR_KEY && pref && Object.hasOwn(FAMILIES, pref));

let catalog: { at: number; models: { id: string; created: number }[] } | null = null;

async function loadCatalog() {
  if (catalog && Date.now() - catalog.at < 3600_000) return catalog.models;
  try {
    const r = await fetch("https://openrouter.ai/api/v1/models", { signal: AbortSignal.timeout(8_000) });
    if (r.ok) {
      // deno-lint-ignore no-explicit-any
      const d = ((await r.json()).data ?? []) as any[];
      catalog = { at: Date.now(), models: d.map((m) => ({ id: String(m.id), created: Number(m.created ?? 0) })) };
    }
  } catch (e) {
    console.error("openrouter catalog", String(e).slice(0, 120));
  }
  return catalog?.models ?? [];
}

/** Список id для семейства: ручной из секрета, иначе самые свежие из каталога, плюс запасные */
async function candidates(key: string): Promise<string[]> {
  const fam = FAMILIES[key];
  const manual = (Deno.env.get(`OPENROUTER_MODEL_${key.toUpperCase()}`) ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  const models = await loadCatalog();
  const found = models.filter((m) => fam.re.test(m.id) && !m.id.includes(":")).sort((a, b) => b.created - a.created).map((m) => m.id);
  const ids = [...manual, ...found.slice(0, 2), ...fam.fallback];
  return [...new Set(ids)].slice(0, 3); // OpenRouter принимает до 3 моделей в fallback-цепочке
}

type Msg = { role: "user" | "assistant"; content: string };
type Meter = { micro: number; tin: number; tout: number; model?: string; effort: "low" | "medium"; fast?: boolean };

export async function askOpenRouter(key: string, system: string, messages: Msg[], maxTokens: number, meter: Meter, exact?: string): Promise<string | null> {
  const ids = exact ? [exact] : await candidates(key);
  const res = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${OR_KEY}`,
      "HTTP-Referer": "https://kimaro.io/",
      "X-Title": "Kimaro",
    },
    signal: AbortSignal.timeout(90_000),
    body: JSON.stringify({
      model: ids[0],
      models: ids, // если первая недоступна — OpenRouter сам пойдёт по списку
      messages: [{ role: "system", content: system }, ...messages],
      max_tokens: maxTokens + 2000, // запас под рассуждения у думающих моделей
      reasoning: { effort: meter.effort, exclude: true },
      usage: { include: true },
      // Не отдаём переписку провайдерам, которые учатся на данных
      provider: { data_collection: "deny", sort: "latency" }, // самый быстрый поставщик, а не самый дешёвый
    }),
  });
  if (!res.ok) throw new Error(`openrouter ${res.status}: ${(await res.text()).slice(0, 300)}`);
  const data = await res.json();
  const cost = Number(data.usage?.cost ?? NaN);
  const tin = Number(data.usage?.prompt_tokens ?? 0), tout = Number(data.usage?.completion_tokens ?? 0);
  meter.tin += tin;
  meter.tout += tout;
  meter.model = String(data.model ?? ids[0]);
  meter.micro += Number.isFinite(cost) && cost > 0
    ? cost * 1_000_000 // реальная цена от OpenRouter, $ → µ$
    : 2 * tin + 10 * tout; // цена не пришла — считаем как Sonnet, чтобы не раздавать бесплатно
  console.log("openrouter", key, "->", String(data.model ?? ids[0]));
  const text = String(data.choices?.[0]?.message?.content ?? "").trim();
  return text || null;
}
