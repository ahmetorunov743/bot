-- Модели по тарифам (этап 3): Free — nemo; Plus — mini/sonnet; Pro — nemotron/sonnet/opus;
-- Бизнес: директор — nova/opus, исполнитель — nemotron. Старые значения оставлены, сервер их понимает как «по умолчанию».
alter table public.profiles drop constraint if exists profiles_model_pref_check;
alter table public.profiles add constraint profiles_model_pref_check
  check (model_pref in ('best', 'fast', 'gpt', 'grok', 'deepseek', 'nova', 'nemotron', 'qwen', 'kimi',
                        'nemo', 'mini', 'sonnet', 'opus'));
