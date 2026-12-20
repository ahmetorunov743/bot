// Языки интерфейса. Ключ — исходная русская строка, {0}, {1} — подстановки.
// По умолчанию — язык телефона, если он есть в списке, иначе английский.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n_data.dart';

const kLangs = <String, String>{
  'en': 'English',
  'ru': 'Русский',
  'ar': 'العربية',
  'hi': 'हिन्दी',
};

final appLang = ValueNotifier<String>('en');

bool get isRtl => appLang.value == 'ar';

Future<void> loadLang() async {
  String? saved;
  try {
    saved = (await SharedPreferences.getInstance()).getString('lang');
  } catch (_) {}
  if (saved != null && kLangs.containsKey(saved)) {
    appLang.value = saved;
    return;
  }
  final sys = ui.PlatformDispatcher.instance.locale.languageCode;
  appLang.value = kLangs.containsKey(sys) ? sys : 'en';
}

Future<void> setLang(String code) async {
  if (!kLangs.containsKey(code)) return;
  appLang.value = code;
  try {
    await (await SharedPreferences.getInstance()).setString('lang', code);
  } catch (_) {}
}

String tr(String key, [List<Object?> args = const []]) {
  final lang = appLang.value;
  var s = (lang == 'ru' ? kRu[key] : kTr[lang]?[key]) ?? (lang == 'ru' ? key : kTr['en']?[key] ?? key);
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i] ?? ''}');
  }
  return s;
}

/// Ошибки сервера показываем на языке приложения по коду, а не текстом с сервера.
String serverError(Object? d, String fallback) {
  final code = d is Map ? d['error'] : null;
  return switch (code) {
    'limit' => tr('Бесплатные сообщения на сегодня закончились. Продолжим завтра — или подключи подписку.'),
    'month_limit' => tr('Лимит по тарифу на этот месяц закончился. Он обновится 1-го числа.'),
    'window_limit' => tr('Лимит на сейчас закончился. Скоро обновится — загляни через пару часов.'),
    'flood' => tr('Слишком часто. Подожди минутку.'),
    'global_limit' => tr('Сегодня очень много запросов. Попробуй завтра.'),
    'ai' || 'usage' || 'conversation' => tr('Связь с сервером барахлит. Повтори через минутку.'),
    'ai_quota' => tr('Бесплатные серверы сейчас перегружены. Попробуй через пару минут.'),
    'banned' => tr('Аккаунт заблокирован за нарушение правил. Вопросы — в техподдержку.'),
    'config' => tr('Сервис ещё настраивается. Попробуй позже.'),
    'need_account' => tr('Обнови приложение и войди в аккаунт.'),
    'profile' => tr('Не удалось найти профиль. Перезапусти приложение.'),
    'too_long' => tr('Сообщение слишком длинное. Сократи, пожалуйста.'),
    'call' => tr('Этот звонок уже сохранён или устарел.'),
    _ => fallback,
  };
}
