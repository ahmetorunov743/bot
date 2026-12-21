# Кореш с района

ИИ-друг, который базарит как братан. Android-приложение (Flutter) + сервер на Supabase + мозги Claude.

```
[APK] ──> Supabase Edge Function "chat" ──> Claude API
              │
              └─> Postgres: profiles, messages, usage, reports
```

## Что где
- `app/` — Flutter-приложение (экраны: знакомство, чат, настройки)
- `supabase/migrations/001_init.sql` — таблицы и RLS
- `supabase/functions/chat/` — сервер: лимиты, история, память, вызов Claude
- `supabase/functions/chat/persona.ts` — **характер кореша** (правь тут, чтобы менять стиль; копия лежит в `voice-token/`)
- `supabase/functions/voice-token/` — голосовой режим: одноразовый токен Gemini Live + сохранение расшифровки звонка
- `supabase/migrations/003_conversations.sql` — несколько чатов (таблица `conversations`), `voice_calls`

## Настройки сервера (Supabase → Edge Functions → Secrets)
| Секрет | Что это |
|---|---|
| `ANTHROPIC_API_KEY` | ключ с console.anthropic.com (обязательно) |
| `KORESH_MODEL_FREE` / `KORESH_MODEL_PREMIUM` | модели; по умолчанию Haiku 5.5 бесплатным, Opus 5.5 премиуму |
| `GLOBAL_DAILY_LIMIT` | сколько сообщений в сутки на весь сервис (предохранитель кошелька), по умолчанию 3000 |
| `FREE_DAILY_LIMIT` | бесплатных сообщений в день, по умолчанию 30 (звонок = 1 сообщение) |
| `GEMINI_API_KEY` | ключ Gemini: бесплатный текст + голос |
| `VOICE_MODEL` / `VOICE_NAME` | модель и голос звонка, по умолчанию `gemini-4-live` / `Orus` |

Также: Authentication → Sign In / Providers → включить **Allow anonymous sign-ins**.

## Сборка APK
```bash
cd app && flutter build apk --release
```
Готовый файл: `app/build/app/outputs/flutter-apk/app-release.apk`

## Премиум вручную
```sql
update profiles set is_premium = true where id = '<uuid юзера>';
```

## Веб-версия (GitHub Pages)

https://kimaro.io/ (запасной адрес — https://ahmetorunov743.github.io/bot/) — собирается и выкладывается автоматически при пуше в `main`
(`.github/workflows/pages.yml` → ветка `gh-pages`). В вебе только публичный anon-ключ Supabase.
Edge-функции пускают по CORS `https://kimaro.io` и `https://ahmetorunov743.github.io` (доп. домены — секрет `ALLOWED_ORIGINS`).
Голосовой звонок в вебе пока скрыт (нужен плеер на Web Audio).
