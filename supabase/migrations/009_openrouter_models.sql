-- Выбор модели через OpenRouter: юзер выбирает семейство из белого списка, id модели подбирает сервер
alter table public.profiles drop constraint if exists profiles_model_pref_check;
alter table public.profiles add constraint profiles_model_pref_check
  check (model_pref in ('best', 'fast', 'gpt', 'grok', 'deepseek', 'nova', 'nemotron', 'qwen', 'kimi'));
