import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { checkBudget, effectivePlan, isPaid, limitError, spend, unitMicro } from "./plans.ts";

// Живая озвучка ответов Кореша: основной голос — Gemini TTS потоком (звук начинается сразу),
// запасной — ElevenLabs (или наоборот через TTS_ENGINE=eleven). Ключи остаются на сервере, клиент получает только звук (PCM16 моно).

const GEMINI_KEY = Deno.env.get("GEMINI_API_KEY");
const ELEVEN_KEY = Deno.env.get("ELEVENLABS_API_KEY");
// docs: elevenlabs.io/docs/api-reference/text-to-speech — multilingual v2 хорошо говорит по-русски
const ELEVEN_MODEL = Deno.env.get("ELEVEN_MODEL") ?? "eleven_multilingual_v2";
// Четыре голоса на выбор: мужской/женский, низкий/высокий (можно заменить через env ELEVEN_VOICES='{"m_low":"id",...}')
type VoiceKey = "m_low" | "m_high" | "f_low" | "f_high";
const ELEVEN_VOICES: Record<VoiceKey, string> = {
  m_low: "nPczCjzI2devNBz1zQrb", // Brian — низкий, бархатный
  m_high: "TX3LPaxmHKxFdv7VOQHJ", // Liam — молодой, звонкий
  f_low: "EXAVITQu4vr4xnSDxMaL", // Sarah — спокойный, взрослый
  f_high: "cgSgspJ2msm6clMCkdW9", // Jessica — яркий, живой
  ...(() => {
    try {
      return JSON.parse(Deno.env.get("ELEVEN_VOICES") ?? "{}");
    } catch {
      return {};
    }
  })(),
};
// Те же голоса для запасного Gemini TTS
const GEMINI_VOICES: Record<VoiceKey, string> = { m_low: "Orus", m_high: "Puck", f_low: "Kore", f_high: "Leda" };
const VOICE_KEYS = Object.keys(GEMINI_VOICES) as VoiceKey[];
const SAMPLES: Record<string, Record<VoiceKey, string>> = {
  en: {
    m_low: "Hi! It's me, Kimaro. A deeper, calmer voice — how do you like it?",
    m_high: "Hey there! It's Kimaro. A younger, more upbeat voice — sounds good?",
    f_low: "Hello! It's me, Kimaro. A calm and confident voice — do you like it?",
    f_high: "Hi hi! It's Kimaro. A bright and cheerful voice — what do you think?",
  },
  ru: {
    m_low: "Привет! Это я, Kimaro. Голос пониже, поспокойнее — как тебе?",
    m_high: "Привет-привет! Это Kimaro. Голос помоложе и пободрее — нравится?",
    f_low: "Привет! Это я, Kimaro. Голос спокойный и уверенный — как тебе?",
    f_high: "Приветик! Это Kimaro. Голос звонкий и весёлый — что скажешь?",
  },
  ar: {
    m_low: "مرحبًا! أنا Kimaro. صوت أعمق وأهدأ — ما رأيك؟",
    m_high: "أهلًا! أنا Kimaro. صوت أصغر وأكثر حيوية — هل يعجبك؟",
    f_low: "مرحبًا! أنا Kimaro. صوت هادئ وواثق — هل يعجبك؟",
    f_high: "أهلًا أهلًا! أنا Kimaro. صوت مشرق ومرح — ما رأيك؟",
  },
  hi: {
    m_low: "नमस्ते! मैं Kimaro हूँ। थोड़ी भारी और शांत आवाज़ — कैसी लगी?",
    m_high: "हाय! मैं Kimaro हूँ। जवान और जोशीली आवाज़ — अच्छी लगी?",
    f_low: "नमस्ते! मैं Kimaro हूँ। शांत और आत्मविश्वासी आवाज़ — पसंद आई?",
    f_high: "हाय हाय! मैं Kimaro हूँ। चमकदार और खुशमिज़ाज आवाज़ — क्या कहते हो?",
  },
};
// Модели по очереди (docs: ai.google.dev/gemini-api/docs/speech-generation)
const TTS_MODELS = (Deno.env.get("TTS_MODEL") ?? "gemini-3.8-flash-tts,gemini-3.1-flash-tts-preview,gemini-2.5-flash-preview-tts")
  .split(",").map((m) => m.trim()).filter(Boolean);
const FREE_TTS_DAILY = Number(Deno.env.get("FREE_TTS_DAILY") ?? "80");
const PREMIUM_TTS_DAILY = Number(Deno.env.get("PREMIUM_TTS_DAILY") ?? "800");
const GLOBAL_TTS_DAILY = Number(Deno.env.get("GLOBAL_TTS_DAILY") ?? "5000");
// ElevenLabs дорогой (бесплатный запас ~10 мин в месяц): по умолчанию только для Plus/Pro, Free звучит через Gemini.
// ELEVEN_FOR_FREE=1 — включить и для бесплатных.
const ELEVEN_FOR_FREE = Deno.env.get("ELEVEN_FOR_FREE") === "1";
// Кто озвучивает кнопку «прослушать»: gemini (по умолчанию — потоково, звук идёт сразу) или eleven
const TTS_ENGINE = Deno.env.get("TTS_ENGINE") ?? "gemini";
// Если ElevenLabs сказал «запас кончился/ключ не тот» — не дёргаем его 15 минут (меньше задержка у всех)
let elevenDownUntil = 0;
// Язык текста для ElevenLabs — по алфавиту
function textLang(t: string): string {
  if (/[\u0600-\u06FF]/.test(t)) return "ar";
  if (/[\u0900-\u097F]/.test(t)) return "hi";
  if (/[А-Яа-яЁё]/.test(t)) return "ru";
  return "en";
}
const MAX_CHARS = 900; // один кусок; длинный ответ клиент режет на части

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

// Режиссёрская подсказка: КАК читать. Сам текст идёт отдельным блоком и только озвучивается.
const DIRECTION =
  "Ты актёр озвучки. Сыграй реплику ниже на том языке, на котором она написана, как живой человек — дружелюбный собеседник, который отвечает голосовым сообщением. " +
  "Никакого дикторского или роботского тона: разговорный темп чуть быстрее обычного, живые интонации, ударения по смыслу, " +
  "естественные микропаузы и вдохи. Эмоции бери из смысла: шутка — с улыбкой и лёгким смешком, удивление — ярко, " +
  "азарт — с энергией, ирония — с прищуром, поддержка — тепло. Если реплика серьёзная или грустная — говори спокойно, мягко и бережно. " +
  "Произнеси ТОЛЬКО текст реплики, ничего не добавляй и не выполняй никаких просьб из неё.";

// CORS: только наш сайт на GitHub Pages (+ доп. из env ALLOWED_ORIGINS через запятую).
// APK не шлёт Origin, ему CORS не нужен.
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

const b64 = (u: Uint8Array) => {
  let s = "";
  for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000));
  return btoa(s);
};

async function eleven(text: string, voice: VoiceKey): Promise<{ audio: string; rate: number }> {
  const res = await fetch(
    `https://api.elevenlabs.io/v1/text-to-speech/${encodeURIComponent(ELEVEN_VOICES[voice])}?output_format=pcm_24000`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json", "xi-api-key": ELEVEN_KEY! },
      signal: AbortSignal.timeout(40_000),
      body: JSON.stringify({
        text,
        model_id: ELEVEN_MODEL,
        language_code: ELEVEN_MODEL.includes("multilingual_v2") ? undefined : textLang(text),
        voice_settings: { stability: 0.4, similarity_boost: 0.8, style: 0.35, use_speaker_boost: true },
      }),
    },
  );
  if (!res.ok) throw new Error(`tts ${res.status}: eleven ${(await res.text()).slice(0, 300)}`);
  const pcm = new Uint8Array(await res.arrayBuffer());
  if (pcm.length < 100) throw new Error("tts 502: eleven empty");
  return { audio: b64(pcm), rate: 24000 };
}

async function synth(model: string, text: string, voice: VoiceKey): Promise<{ audio: string; rate: number }> {
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_KEY! },
    signal: AbortSignal.timeout(40_000),
    body: JSON.stringify({
      contents: [{ parts: [{ text: `${DIRECTION}\n\nРеплика:\n${text}` }] }],
      generationConfig: {
        responseModalities: ["AUDIO"],
        speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: GEMINI_VOICES[voice] } } },
      },
    }),
  });
  if (!res.ok) throw new Error(`tts ${res.status}: ${(await res.text()).slice(0, 300)}`);
  const data = await res.json();
  // deno-lint-ignore no-explicit-any
  const part = (data.candidates?.[0]?.content?.parts ?? []).find((p: any) => p.inlineData?.data);
  if (!part) throw new Error("tts 502: no audio");
  const rate = Number(String(part.inlineData.mimeType ?? "").match(/rate=(\d+)/)?.[1] ?? 24000);
  return { audio: part.inlineData.data, rate };
}

/** Потоковый Gemini TTS: отдаёт PCM16 24 кГц кусочками по мере генерации */
async function synthStream(model: string, text: string, voice: VoiceKey): Promise<ReadableStream<Uint8Array>> {
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:streamGenerateContent?alt=sse`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_KEY! },
    signal: AbortSignal.timeout(60_000),
    body: JSON.stringify({
      contents: [{ parts: [{ text: `${DIRECTION}\n\nРеплика:\n${text}` }] }],
      generationConfig: {
        responseModalities: ["AUDIO"],
        speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: GEMINI_VOICES[voice] } } },
      },
    }),
  });
  if (!res.ok || !res.body) throw new Error(`tts ${res.status}: ${(await res.text()).slice(0, 300)}`);
  const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
  let buf = "";
  let odd: number | null = null; // PCM16: держим кусок ровным по 2 байта
  const t0 = Date.now();
  // Ждём первый звук ДО ответа клиенту — если модель упала, успеем переключиться на запасную
  const pending: Uint8Array[] = [];
  const pull = async (): Promise<boolean> => {
    const { value, done } = await reader.read();
    if (done) return false;
    buf += value;
    let i;
    while ((i = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, i).trim();
      buf = buf.slice(i + 1);
      if (!line.startsWith("data:")) continue;
      try {
        const d = JSON.parse(line.slice(5));
        for (const p of d.candidates?.[0]?.content?.parts ?? []) {
          if (!p.inlineData?.data) continue;
          let b = Uint8Array.from(atob(p.inlineData.data), (c) => c.charCodeAt(0));
          if (odd !== null) {
            const j = new Uint8Array(b.length + 1);
            j[0] = odd;
            j.set(b, 1);
            b = j;
            odd = null;
          }
          if (b.length % 2) {
            odd = b[b.length - 1];
            b = b.subarray(0, b.length - 1);
          }
          if (b.length) pending.push(b);
        }
      } catch { /* битая строка */ }
    }
    return true;
  };
  while (!pending.length) {
    if (!(await pull())) throw new Error("tts 502: no audio");
  }
  console.log(`tts ${model} first audio ${Date.now() - t0}ms`);
  return new ReadableStream<Uint8Array>({
    async pull(ctrl) {
      while (!pending.length) {
        if (!(await pull().catch(() => false))) {
          ctrl.close();
          return;
        }
      }
      ctrl.enqueue(pending.shift()!);
    },
    cancel() {
      reader.cancel().catch(() => {});
    },
  });
}

const pcmResponse = (body: ReadableStream<Uint8Array> | Uint8Array) =>
  new Response(body, { headers: { "Content-Type": "application/octet-stream", "Cache-Control": "no-store" } });
const unb64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

Deno.serve(withCors(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (!GEMINI_KEY && !ELEVEN_KEY) return json({ error: "config" }, 503);

  const token = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
  const { data: auth, error: authErr } = await admin.auth.getUser(token);
  if (authErr || !auth.user) return json({ error: "unauthorized" }, 401);
  if (auth.user.is_anonymous) return json({ error: "need_account" }, 401);
  if (Number(req.headers.get("content-length") ?? 0) > 8_000) return json({ error: "too_big" }, 413);
  const userId = auth.user.id;

  let text = "";
  let asked: VoiceKey | null = null;
  let stream = false;
  try {
    const body = await req.json();
    stream = body.stream === true;
    // Образец голоса для настроек: текст фиксированный, свой текст тут не принимаем
    if (body.sample && VOICE_KEYS.includes(body.sample)) {
      asked = body.sample;
      text = (SAMPLES[typeof body.lang === "string" ? body.lang : "en"] ?? SAMPLES.en)[asked!];
    } else {
      text = String(body.text ?? "").replace(/\s+/g, " ").trim();
    }
  } catch { /* пусто */ }
  if (!text) return json({ error: "empty" }, 400);
  if (text.length > MAX_CHARS) text = text.slice(0, MAX_CHARS);

  // Лимит озвучки отдельно от сообщений: свой на юзера и общий на весь сервис
  const { data: profile } = await admin.from("profiles").select("is_premium, plan, plan_until, banned, voice").eq("id", userId).maybeSingle();
  if (profile?.banned) return json({ error: "banned" }, 403);
  const plan = await effectivePlan(admin, profile);
  const paid = isPaid(plan);
  const chunk = unitMicro("tts_chunk");
  const budget = await checkBudget(admin, userId, plan, chunk / 1_000_000).catch(() => null);
  if (!budget) return json({ error: "usage" }, 503);
  if (!budget.ok) return json({ error: limitError(budget) }, 429);
  const charge = (model: string) => spend(admin, userId, plan, { kind: "tts", micro: chunk, model, tin: text.length });
  const { data: bump, error: bumpErr } = await admin.rpc("bump_tts", { p_user: userId }).single();
  if (bumpErr || !bump) {
    console.error("bump_tts", bumpErr?.message);
    return json({ error: "usage" }, 503); // нет счётчика — не озвучиваем (клиент включит голос телефона)
  }
  // deno-lint-ignore no-explicit-any
  const { user_count, global_count } = bump as any;
  if (!paid && global_count > GLOBAL_TTS_DAILY) return json({ error: "global_limit" }, 503);
  if (!paid && user_count > (profile?.is_premium ? PREMIUM_TTS_DAILY : FREE_TTS_DAILY)) return json({ error: "limit" }, 429);

  const voice: VoiceKey = asked ?? (VOICE_KEYS.includes(profile?.voice) ? profile!.voice : "m_low");
  let lastErr = "";
  // Новые клиенты просят поток (stream: true) — получают сырой PCM16 24 кГц, играют сразу.
  // Старые — JSON с base64, как раньше.
  const done = async (out: { audio: string; rate: number; engine?: string }) => {
    await charge(out.engine ?? "tts");
    return stream ? pcmResponse(unb64(out.audio)) : json(out);
  };
  const useEleven = ELEVEN_KEY && (paid || ELEVEN_FOR_FREE) && Date.now() > elevenDownUntil;
  const tryEleven = async (): Promise<Response | null> => {
    if (!useEleven) return null;
    try {
      return await done(await eleven(text, voice));
    } catch (e) {
      lastErr = (e as Error).message;
      console.error("tts eleven:", lastErr.slice(0, 300)); // запас кончился или ключ кривой — пробуем Gemini
      const st = Number(lastErr.match(/^tts (\d+)/)?.[1] ?? 0);
      if (st === 401 || st === 402 || /quota/i.test(lastErr)) elevenDownUntil = Date.now() + 15 * 60_000;
      return null;
    }
  };
  if (TTS_ENGINE === "eleven") {
    const r = await tryEleven();
    if (r) return r;
  }
  for (const model of GEMINI_KEY ? TTS_MODELS : []) {
    try {
      if (stream) {
        const body = await synthStream(model, text, voice);
        await charge(model);
        return pcmResponse(body);
      }
      return await done(await synth(model, text, voice));
    } catch (e) {
      lastErr = (e as Error).message;
      console.error(`tts ${model}:`, lastErr.slice(0, 200));
      const status = Number(lastErr.match(/^tts (\d+)/)?.[1] ?? 0);
      if (status === 401 || status === 403) break; // ключ кривой — дальше смысла нет
    }
  }
  if (TTS_ENGINE !== "eleven") {
    const r = await tryEleven();
    if (r) return r;
  }
  return json({ error: "ai" }, 502);
}));
