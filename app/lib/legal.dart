import 'package:flutter/material.dart';

import 'config.dart';
import 'i18n.dart';
import 'theme.dart';
import 'visuals.dart';

enum LegalDoc { privacy, terms, about }

void openLegal(BuildContext context, LegalDoc doc) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => LegalScreen(doc: doc)));
}

class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, required this.doc});
  final LegalDoc doc;

  String get _title => switch (doc) {
        LegalDoc.privacy => tr('Политика конфиденциальности'),
        LegalDoc.terms => tr('Условия использования'),
        LegalDoc.about => tr('О компании'),
      };

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final ru = appLang.value == 'ru';
    final sections = switch (doc) {
      LegalDoc.privacy => ru ? _privacy : _privacyEn,
      LegalDoc.terms => ru ? _terms : _termsEn,
      LegalDoc.about => ru ? _about : _aboutEn,
    };
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          if (doc == LegalDoc.about) ...[
            const SizedBox(height: 12),
            const Center(child: OrvenaLogo(size: 72)),
            const SizedBox(height: 14),
            const Center(child: Text('ORVENA DIGITAL', style: TextStyle(fontSize: 20, letterSpacing: 4, fontWeight: FontWeight.w600))),
            const SizedBox(height: 24),
          ] else
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(tr('Редакция от {0}', [legalDate]), style: TextStyle(color: k.muted)),
            ),
          for (final (h, body) in sections) ...[
            // Фото основателя — над разделом «Основатель»
            if (doc == LegalDoc.about && (h == 'Основатель' || h == 'Founder')) ...[
              Center(
                child: Container(
                  decoration: ShapeDecoration(
                    shape: smooth(28, side: BorderSide(color: kAccent.withValues(alpha: 0.35))),
                    shadows: const [BoxShadow(color: Color(0x59000000), blurRadius: 30, offset: Offset(0, 8))],
                  ),
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset('assets/about/founder.jpg', width: 260, height: 325, fit: BoxFit.cover, cacheWidth: 720),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(h, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(body, style: const TextStyle(fontSize: 15.5, height: 1.45)),
            const SizedBox(height: 18),
          ],
        ],
      ),
    );
  }
}

const _privacy = <(String, String)>[
  ('Кто мы', 'Приложение Kimaro создано компанией Orvena Digital (основатель — Ахмед Орунов, Дубай, ОАЭ). Здесь написано, какие данные мы собираем и зачем.'),
  ('Что мы храним', '• Почту и хэш пароля — для входа в аккаунт.\n• Имя и настройки общения (язык, режимы «Пацан», «Грубый», «Весёлый»).\n• Твои чаты и сообщения — чтобы ты видел историю, а Kimaro помнил контекст.\n• Короткие заметки о тебе, которые Kimaro сам выделяет из разговора (имя, интересы и т.п.), — чтобы отвечать точнее.\n• Счётчики сообщений и журнал расходов по тарифу (какая модель, сколько токенов) — для лимитов.\n• Жалобы и обращения в поддержку — чтобы разбирать проблемы.\n• Если подключишь GitHub — токен доступа, в зашифрованном виде. Мы никогда не показываем его приложению.\n• Файлы, которые ты прикрепляешь к сообщениям (фото, видео, документы), картинки и документы, которые Kimaro делает для тебя, — в закрытом хранилище, доступном только тебе.'),
  ('Кто обрабатывает данные', 'Данные хранятся у Supabase (база данных и сервер). Чтобы ответить, текст твоего сообщения и часть истории отправляются нейросети (Groq, Google Gemini или Anthropic — в зависимости от настройки сервера; если в Plus или Pro ты выбрал другую модель — GPT, Grok, DeepSeek, Amazon Nova, NVIDIA, Qwen или Kimi — запрос идёт через сервис OpenRouter к её разработчику, только к провайдерам, которые не обучаются на данных). Голосовой звонок работает на Google Gemini (в звонке Kimaro видит последние сообщения этого чата, чтобы продолжить разговор); живая озвучка ответов — ElevenLabs в Plus и Pro, Google Gemini на Free и как запасной вариант. Когда Kimaro ищет в интернете, твой поисковый запрос уходит сервису Tavily. Картинки рисует Google Gemini: описание картинки уходит Google, а готовая картинка хранится в закрытом хранилище Supabase, доступном только тебе; распознавание голоса в браузере может выполняться сервисом браузера (например, Google в Chrome). Прикреплённые фото и PDF разбирает Anthropic, видео — Google Gemini. Документы Word, Excel, PowerPoint и PDF по твоей просьбе собирает Anthropic (Claude) в изолированной среде; после сборки копия у Anthropic удаляется, а файл хранится у нас, доступный только тебе. Подписки оплачиваются через Google Play — данные карты получает Google, нам они не передаются.'),
  ('Общая база знаний', 'Когда Kimaro ищет что-то в интернете, он может сохранить общий факт о мире (например, глубину океана или расстояние между городами) со ссылкой на источник, чтобы быстрее отвечать всем пользователям. Туда попадают только факты из открытых источников, найденные поиском, — не твои сообщения, не имя, не контакты и ничего личного; факты с личными данными автоматически отбрасываются. У факта есть срок годности, после него он удаляется. При удалении аккаунта связь фактов с тобой стирается.'),
  ('Что мы НЕ делаем', 'Не продаём твои данные. Не показываем рекламу по твоей переписке. Не читаем чаты без причины — только при разборе жалобы или по требованию закона.'),
  ('Твои права', 'Ты можешь удалить любой чат или всю переписку в настройках, а также полностью удалить аккаунт — тогда удаляются все твои данные. Пустые чаты удаляются автоматически через 90 дней.'),
  ('Возраст', 'Приложение только для тех, кому 18+.'),
  ('Безопасность', 'Соединение шифруется (HTTPS). Доступ к данным ограничен: каждый пользователь видит только своё. Ключи нейросетей хранятся только на сервере.'),
  ('Изменения', 'Если политика поменяется, мы обновим этот текст и дату редакции.'),
];

const _privacyEn = <(String, String)>[
  ('Who we are', 'Kimaro is made by Orvena Digital (founder: Akhmed Orunov, Dubai, UAE). This page explains what data we collect and why.'),
  ('What we store', '• Your email and a password hash — to sign you in.\n• Your name and conversation settings (language, “Buddy”, “Rough” and “Fun” modes).\n• Your chats and messages — so you can see your history and Kimaro keeps the context.\n• Short notes about you that Kimaro picks up from the conversation (name, interests, etc.) — to give better answers.\n• Message counters and a usage log for your plan (which model, how many tokens) — for limits.\n• Reports and support requests — to fix problems.\n• If you connect GitHub — an encrypted access token. It is never shown to the app.\n• Files you attach (photos, videos, documents) and images and documents Kimaro makes for you — in private storage that only you can access.'),
  ('Who processes data', 'Data is stored with Supabase (database and server). To answer, your message and part of the history are sent to an AI model (Groq, Google Gemini or Anthropic, depending on server settings; if you pick another model on Plus or Pro — GPT, Grok, DeepSeek, Amazon Nova, NVIDIA, Qwen or Kimi — the request goes through OpenRouter to its developer, only to providers that do not train on data). Voice calls run on Google Gemini (during a call Kimaro sees the latest messages of the chat to continue the conversation); live voice playback uses ElevenLabs on Plus and Pro, and Google Gemini on Free and as a fallback. When Kimaro searches the web, your search query goes to Tavily. Images are generated by Google Gemini: the description goes to Google, and the result is kept in private Supabase storage available only to you; speech recognition in a browser may be done by the browser vendor (e.g. Google in Chrome). Attached photos and PDFs are analysed by Anthropic, videos by Google Gemini. Word, Excel, PowerPoint and PDF documents you ask for are built by Anthropic (Claude) in an isolated environment; afterwards the copy at Anthropic is deleted and the file is kept with us, available only to you. Subscriptions are paid via Google Play — card details go to Google and are never shared with us.'),
  ('Shared knowledge base', 'When Kimaro searches the web, it may save a general fact about the world (for example, the depth of an ocean or the distance between cities) with a link to the source, to answer everyone faster. Only facts from public sources found by search are saved — never your messages, name, contacts or anything personal; facts with personal data are discarded automatically. Facts expire and are then deleted. When you delete your account, the link between facts and you is erased.'),
  ('What we do NOT do', 'We do not sell your data. We do not show ads based on your chats. We do not read chats without a reason — only when reviewing a report or when required by law.'),
  ('Your rights', 'You can delete any chat or your whole history in Settings, and delete your account entirely — then all your data is deleted. Empty chats are deleted automatically after 90 days.'),
  ('Age', 'The app is for people aged 18 and over.'),
  ('Security', 'Connections are encrypted (HTTPS). Access is restricted: each user sees only their own data. AI keys are stored only on the server.'),
  ('Changes', 'If this policy changes, we will update this text and the revision date.'),
];

const _terms = <(String, String)>[
  ('Что это', 'Kimaro — ИИ-ассистент. Он может ошибаться. Его ответы — не медицинская, юридическая или финансовая консультация: по серьёзным вопросам обращайся к специалисту.'),
  ('Кому можно', 'Только пользователям 18+.'),
  ('Нельзя', '• Использовать сервис для насилия, мошенничества, взлома, травли, незаконного контента.\n• Пытаться обойти лимиты, ломать сервис, подбирать чужие пароли, автоматизировать запросы.\n• Выдавать ответы ИИ за мнение конкретного человека.'),
  ('Файлы и код', 'Kimaro может генерировать файлы (HTML, CSS, PHP, PDF и др.). Проверяй код перед запуском — ты отвечаешь за то, как его используешь.'),
  ('Плагины', 'Плагин GitHub работает только с твоего разрешения. Любые изменения в репозитории — только после твоего явного «да».'),
  ('Тарифы', '• Free — бесплатно, с ограниченным лимитом.\n• Plus — \$7.5 в месяц: лимит в 4 раза больше, чем на Free, подробные ответы, хранилище файлов. Только помесячно.\n• Pro — \$20 в месяц или со скидкой 20% при оплате за год: больше всего сообщений, премиум-модели, больше картинок и места для файлов, плагины.\n• Бизнес — для компаний: место директора \$30 в месяц, исполнителя \$15 в месяц, годовая оплата со скидкой 20%.\nPlus и Pro можно попробовать бесплатно 7 дней. Лимит обновляется в течение дня порциями, а раз в месяц — полностью; точные значения могут меняться.'),
  ('Как расходуется запас', 'У каждого тарифа — общий запас на всё: переписку, файлы и сайты, картинки, звонки и озвучку. Звонки и более умные модели расходуют его быстрее. Насколько запас израсходован, видно в Настройки → Подписка. Запас обновляется 1-го числа каждого месяца, неистраченное не переносится.'),
  ('Честное использование', 'Подписка Free, Plus и Pro — для личного использования одним человеком, в Бизнесе — одно место на одного сотрудника. Нельзя перепродавать доступ, делиться аккаунтом и гонять запросы скриптами. При злоупотреблении мы можем приостановить подписку.'),
  ('Оплата и отмена', 'В Android-приложении подписка оплачивается через Google Play и продлевается автоматически каждый месяц, пока ты её не отменишь. Отменить можно в любой момент в Google Play → Профиль → Платежи и подписки → Подписки — доступ сохранится до конца оплаченного периода. Возвраты — по правилам Google Play. Пробный период — 7 дней: Google Play попросит привязать способ оплаты, но до конца пробного периода ничего не спишет; за сутки до конца приложение напомнит об этом. Если отменить до конца пробного периода, ничего не спишется. Подписка привязана к аккаунту Kimaro, из которого оформлена. Тариф Бизнес оплачивается на сайте картой через Stripe; счета, карта и отмена — в разделе «Счета и оплата». Вопросы по оплате — через Настройки → Техподдержка.'),
  ('Жалобы и поддержка', 'Пожаловаться на ответ Kimaro можно прямо в чате, написать в поддержку — в Настройки → Техподдержка.'),
  ('Блокировка', 'Мы можем ограничить доступ при нарушении этих условий.'),
  ('Ответственность', 'Сервис предоставляется «как есть», в бета-версии. Мы стараемся, чтобы всё работало, но не гарантируем отсутствие сбоев.'),
];

const _termsEn = <(String, String)>[
  ('What this is', 'Kimaro is an AI assistant. It can make mistakes. Its answers are not medical, legal or financial advice: for serious matters, consult a professional.'),
  ('Who can use it', 'Users aged 18 and over only.'),
  ('Not allowed', '• Using the service for violence, fraud, hacking, harassment or illegal content.\n• Trying to bypass limits, break the service, guess other people\'s passwords or automate requests.\n• Presenting AI answers as the opinion of a real person.'),
  ('Files and code', 'Kimaro can generate files (HTML, CSS, PHP, PDF, etc.). Review code before running it — you are responsible for how you use it.'),
  ('Plugins', 'The GitHub plugin works only with your permission. Any change to a repository happens only after your explicit “yes”.'),
  ('Plans', '• Free — no charge, with a limited allowance.\n• Plus — \$7.5 per month: 4 times the Free allowance, detailed answers, file storage. Monthly only.\n• Pro — \$20 per month, or 20% off when paid yearly: the most messages, premium models, more images and file storage, plugins.\n• Business — for companies: director seat \$30 per month, member seat \$15 per month, 20% off when paid yearly.\nPlus and Pro come with a 7-day free trial. The allowance refills in portions during the day and fully once a month; exact values may change.'),
  ('How the allowance is used', 'Each plan has one shared allowance for everything: chat, files and websites, images, voice calls and voice playback. Calls and smarter models use it faster. How much is used is shown in Settings → Subscription. The allowance resets on the 1st of each month; unused allowance does not carry over.'),
  ('Fair use', 'Free, Plus and Pro subscriptions are for personal use by one person; in Business, one seat is for one employee. Reselling access, sharing an account or running scripted requests is not allowed. We may suspend a subscription in case of abuse.'),
  ('Payment and cancellation', 'In the Android app, subscriptions are paid via Google Play and renew automatically every month until you cancel. You can cancel anytime in Google Play → Profile → Payments & subscriptions → Subscriptions — access continues until the end of the paid period. Refunds follow Google Play rules. The free trial lasts 7 days: Google Play asks you to add a payment method but charges nothing until the trial ends, and the app reminds you a day before. Cancel before it ends and you won\'t be charged. A subscription is tied to the Kimaro account it was purchased from. The Business plan is paid on the website by card via Stripe; invoices, card and cancellation are in “Invoices & payment”. Payment questions — via Settings → Support.'),
  ('Reports and support', 'You can report a Kimaro answer right in the chat and contact support in Settings → Support.'),
  ('Suspension', 'We may restrict access if these terms are violated.'),
  ('Liability', 'The service is provided “as is”, in beta. We do our best to keep everything working but do not guarantee it will be error-free.'),
];

const _about = <(String, String)>[
  ('Orvena Digital', 'Цифровая студия из Дубая. Делаем сайты, веб- и мобильные приложения, разрабатываем решения на искусственном интеллекте — от ассистентов до автоматизации бизнеса.'),
  ('Основатель', 'Ахмед Орунов — разработчик из Дубая. Основал проект Kimaro в 2026 году.'),
  ('Kimaro', 'ИИ-ассистент на каждый день: помогает с вопросами, работой, текстами, кодом и файлами, говорит на твоём языке и умеет общаться так, как тебе удобно — вежливо, по-дружески или с юмором.'),
  ('Откуда имя', 'Kimaro собрано из первых слогов трёх автобрендов, которые нам нравятся: Ki — Kia, Ma — Mazda, Ro — Rolls-Royce. Kimaro не связан с этими компаниями и не является их партнёром.'),
];

const _aboutEn = <(String, String)>[
  ('Orvena Digital', 'A digital studio from Dubai. We build websites, web and mobile apps, and AI solutions — from assistants to business automation.'),
  ('Founder', 'Akhmed Orunov — a developer from Dubai. Founded Kimaro in 2026.'),
  ('Kimaro', 'An everyday AI assistant: helps with questions, work, writing, code and files, speaks your language and talks the way you like — politely, like a friend, or with humour.'),
  ('Where the name comes from', 'Kimaro is made from the first syllables of three car brands we love: Ki — Kia, Ma — Mazda, Ro — Rolls-Royce. Kimaro is not affiliated with or endorsed by these companies.'),
];
