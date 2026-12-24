import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'billing.dart';
import 'main.dart';
import 'support.dart';
import 'theme.dart';
import 'visuals.dart';
import 'trial_reminder.dart';
import 'i18n.dart';

class _PlanInfo {
  const _PlanInfo(this.id, this.title, this.price, this.points, {this.yearly = false, this.trial = false});
  final String id;
  final String title;
  final String price; // запасная цена, если Google Play не ответил
  final List<String> points;
  final bool yearly; // есть годовая со скидкой 20%
  final bool trial; // есть 7 дней бесплатно
}

List<_PlanInfo> get _plans => [
  _PlanInfo('free', 'Free', tr('Бесплатно'), [
    tr('Модель: Mistral Nemo'),
    tr('Сообщения каждый день'),
    tr('Kimaro помнит, что ты о себе рассказываешь'),
    tr('Картинки и звонки — понемногу'),
    tr('Фото и файлы в чате, простые файлы: PDF, HTML, CSS, PHP'),
  ]),
  _PlanInfo('plus', 'Plus', tr('\$7.5 / месяц'), [
    tr('Модели: Claude Sonnet 5.5 и GPT-4o mini'),
    tr('Лимит в 4 раза больше, чем на Free'),
    tr('В 4 раза больше картинок'),
    tr('Надёжное хранилище для твоих файлов'),
    tr('Думает дольше и отвечает подробнее, живая озвучка'),
  ], trial: true),
  _PlanInfo('pro', 'Pro', tr('\$20 / месяц'), [
    tr('Модели на выбор: Nemotron 3 Ultra, Claude Sonnet 5.5, Claude Opus 5.5'),
    tr('Kimaro Код и диагностика машин'),
    tr('Лимит в 3 раза больше, чем на Plus'),
    tr('В 2 раза больше картинок, чем на Plus'),
    tr('В 3 раза больше места для файлов, чем на Plus'),
    tr('Длинные звонки'),
  ], yearly: true, trial: true),
];

String _planTitle(String id) => switch (id) {
      'plus' => 'Plus',
      'pro' => 'Pro',
      'business_director' => tr('Бизнес — директор'),
      'business_member' => tr('Бизнес — исполнитель'),
      _ => 'Free',
    };

String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

String _usd(double v) => v == v.roundToDouble() ? '\$${v.toStringAsFixed(0)}' : '\$${v.toStringAsFixed(2)}';

/// Подписка: текущий тариф, расход за месяц и тарифы.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  BillingState _st = const BillingState();
  String _level = 'ok'; // ok | low | out_window | out_month — без цифр
  DateTime? _resets;
  int? _winPct; // сколько осталось в текущей порции, %
  int? _monthPct; // сколько осталось на месяц, %
  DateTime? _monthResets;
  bool _loading = true;
  String _period = 'month'; // месяц или год (для Pro и Бизнеса)

  final _billing = Billing.instance;

  @override
  void initState() {
    super.initState();
    _load();
    _billing.planVersion.addListener(_load);
    _billing.message.addListener(_onMessage);
    if (Billing.supported) {
      _billing.init().then((_) {
        if (mounted) setState(() {}); // цены из Google Play
        _billing.sync();
      });
    }
  }

  @override
  void dispose() {
    _billing.planVersion.removeListener(_load);
    _billing.message.removeListener(_onMessage);
    super.dispose();
  }

  void _onMessage() {
    final m = _billing.message.value;
    if (m == null || !mounted) return;
    _snack(m);
    _billing.message.value = null;
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 5)));

  Future<void> _load() async {
    try {
      final st = await Billing.loadState();
      final rows = await supa.rpc('my_allowance') as List?;
      final a = rows != null && rows.isNotEmpty ? rows.first as Map : const {};
      if (!mounted) return;
      setState(() {
        _st = st;
        _level = (a['level'] as String?) ?? 'ok';
        _resets = DateTime.tryParse(a['window_ends'] as String? ?? '')?.toLocal();
        _winPct = (a['window_left_pct'] as num?)?.toInt();
        _monthPct = (a['month_left_pct'] as num?)?.toInt();
        _monthResets = DateTime.tryParse(a['month_resets'] as String? ?? '')?.toLocal();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _periodFor(_PlanInfo p) => p.yearly ? _period : 'month';

  String _price(_PlanInfo p) {
    final period = _periodFor(p);
    final o = _billing.option(p.id, period);
    if (o != null) return period == 'year' ? tr('{0} / год', [o.price]) : tr('{0} / месяц', [o.price]);
    if (period == 'year' && p.id == 'pro') return tr('\$192 / год');
    return p.price;
  }

  bool _trialAvailable(_PlanInfo p) {
    if (!p.trial) return false;
    if (Billing.supported && _billing.available) return _billing.option(p.id, _periodFor(p))?.hasTrial ?? false;
    return true; // на сайте просто рассказываем, что пробный период есть в приложении
  }

  void _buy(_PlanInfo p) {
    if (Billing.supported && _billing.available) {
      _billing.buy(p.id, period: _periodFor(p));
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Подписка {0}', [p.title])),
        content: Text(Billing.supported
            ? tr('Google Play сейчас недоступен на этом телефоне. Проверь, что Play Маркет установлен и ты в него вошёл, и попробуй ещё раз.')
            : tr('Plus и Pro оформляются в Android-приложении через Google Play — подписка сразу заработает и здесь, в том же аккаунте.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Понятно'))),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              showSupportSheet(context, category: 'payment');
            },
            child: Text(tr('Техподдержка')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final eff = _st.effective;
    final current = _plans.firstWhere((p) => p.id == eff, orElse: () => _plans.last);
    final showBusiness = kIsWeb || _st.isBusiness; // в Android Бизнес не продаём (правила Google Play)
    return Scaffold(
      appBar: AppBar(title: Text(tr('Подписка'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: Stack(children: [
        // Живой свет под стеклянными карточками (тот же, что в чате)
        const Positioned.fill(child: Aurora(intensity: 1.3)),
        Theme(
          data: Theme.of(context).brightness == Brightness.dark
              ? Theme.of(context).copyWith(
                  filledButtonTheme: FilledButtonThemeData(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF0B0B0D),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                )
              : Theme.of(context),
          child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () async {
                await _billing.sync();
                await _load();
              },
              child: LayoutBuilder(builder: (context, box) {
               final wide = box.maxWidth >= 900;
               final side = wide ? ((box.maxWidth - 1200) / 2).clamp(16.0, double.infinity) : 16.0;
               return ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 16), children: [
                if (_st.launchMode) _launchBanner(k),
                TrialReminder(state: _st),
                // На компьютере блок «Твой тариф» не растягиваем на весь экран
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 640 : double.infinity),
                    child: _currentCard(k, current),
                  ),
                ),
                const SizedBox(height: 16),
                if (!_st.launchMode) ...[
                  _periodSwitch(),
                  const SizedBox(height: 12),
                ],
                if (wide)
                  // На компьютере тарифы стоят рядом, в один ряд
                  IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final (i, w) in [for (final p in _plans) _planCard(p, k), if (showBusiness) _businessCard(k)].indexed) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: w),
                      ],
                    ]),
                  )
                else ...[
                  for (final p in _plans) _planCard(p, k),
                  if (showBusiness) _businessCard(k),
                ],
                const SizedBox(height: 8),
                Text(
                  tr('Лимит общий на всё: переписку, файлы, картинки, звонки и озвучку. Он обновляется в течение дня, а умные модели и звонки расходуют его быстрее. Подробно — в «Условиях использования».{0}', [
                    Billing.supported
                        ? '\n\n${tr('Оплата через Google Play. Пробный период — 7 дней: Google попросит привязать карту, но до конца пробного ничего не спишет. За сутки до конца мы напомним, и ты решишь — оставить подписку или отменить. Отменить можно в любой момент: Google Play → Платежи и подписки → Подписки.')}'
                        : ''
                  ]),
                  style: TextStyle(color: k.muted, fontSize: 13),
                ),
              ]);
              }),
            ),
        ),
      ]),
    );
  }

  Widget _launchBanner(KColors k) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          const Text('🎉', style: TextStyle(fontSize: 24)),
          const SizedBox(width: 12),
          Expanded(child: Text(tr('Сейчас идёт запуск: всем бесплатно открыт Plus. Платить ничего не нужно.'))),
        ]),
      );

  String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  // Окошко «сколько ещё можно» — только проценты и время сброса, без токенов и долларов
  Widget _usageBox(KColors k) {
    Widget bar(String title, int pct, String note) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text(tr('Осталось {0}%', [pct]), style: TextStyle(fontWeight: FontWeight.w700, color: pct <= 20 ? kAccent : null)),
            ]),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: pct / 100,
                minHeight: 8,
                backgroundColor: k.muted.withValues(alpha: 0.2),
                color: pct <= 20 ? kAccent : Colors.green,
              ),
            ),
            const SizedBox(height: 4),
            Text(note, style: TextStyle(color: k.muted, fontSize: 12)),
          ]),
        );
    final w = _winPct!, m = _monthPct!;
    final winNote = _resets != null
        ? tr('Обновится в {0}', [_hm(_resets!)])
        : tr('Полный запас — отсчёт начнётся с первого сообщения');
    final monthNote = _monthResets != null ? tr('Обновится {0}', [_date(_monthResets!)]) : tr('Обновится 1-го числа');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
      decoration: BoxDecoration(color: k.muted.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        bar(tr('Сейчас'), w, winNote),
        bar(tr('На месяц'), m, monthNote),
      ]),
    );
  }

  Widget _currentCard(KColors k, _PlanInfo current) {
    final eff = _st.effective;
    final isPlay = _st.source == 'play' && _st.plan != 'free';
    final biz = _st.business;
    return GlassCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Твой тариф: {0}', [_planTitle(eff)]), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        if (_st.until != null && _st.plan != 'free' && eff == _st.plan)
          Text(
            _st.trial
                ? tr('Пробный период до {0}', [_date(_st.until!)])
                : _st.autoRenewing == false
                    ? tr('Продление отключено. Подписка работает до {0}', [_date(_st.until!)])
                    : tr('до {0}', [_date(_st.until!)]),
            style: TextStyle(color: k.muted),
          ),
        if (eff == 'business_director' && biz != null)
          Text(tr('Мест: директоров {0}, исполнителей {1}', [biz['directors'] ?? 0, biz['members'] ?? 0]), style: TextStyle(color: k.muted)),
        const SizedBox(height: 10),
        // Без цифр и без полоски: только «в норме / скоро закончится / закончился»
        Row(children: [
          Icon(
            _level == 'ok' ? Icons.check_circle_rounded : _level == 'low' ? Icons.error_outline_rounded : Icons.hourglass_bottom_rounded,
            size: 18,
            color: _level == 'ok' ? Colors.green : kAccent,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              switch (_level) {
                'out_month' => tr('Лимит на этот месяц закончился — обновится 1-го числа'),
                'out_window' => _resets != null
                    ? tr('Лимит на сейчас закончился — обновится в {0}', [
                        '${_resets!.hour.toString().padLeft(2, '0')}:${_resets!.minute.toString().padLeft(2, '0')}'
                      ])
                    : tr('Лимит на сейчас закончился — скоро обновится'),
                'low' => tr('Лимит скоро закончится'),
                _ => tr('Лимит в норме'),
              },
              style: TextStyle(color: k.muted),
            ),
          ),
        ]),
        if (_winPct != null && _monthPct != null) ...[
          const SizedBox(height: 12),
          _usageBox(k),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (Billing.supported && isPlay)
            OutlinedButton.icon(
              onPressed: () => _billing.manage(productId: _st.playProduct),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: Text(tr('Управлять подпиской')),
            ),
          if (Billing.supported)
            ValueListenableBuilder<bool>(
              valueListenable: _billing.busy,
              builder: (_, busy, __) => TextButton.icon(
                onPressed: busy ? null : _billing.restore,
                icon: const Icon(Icons.restore, size: 18),
                label: Text(tr('Восстановить покупки')),
              ),
            ),
          if (kIsWeb && _st.source == 'stripe')
            OutlinedButton.icon(
              onPressed: () async {
                final e = await BusinessBilling.portal();
                if (e != null && mounted) _snack(_bizError(e));
              },
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: Text(tr('Счета и оплата')),
            ),
        ]),
      ]),
    );
  }

  Widget _periodSwitch() => Center(
        child: SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'month', label: Text(tr('Помесячно'))),
            ButtonSegment(value: 'year', label: Text(tr('За год −20%'))),
          ],
          selected: {_period},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _period = s.first),
        ),
      );

  Widget _badge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        // Тёмная подложка: на стекле поверх оранжевого света плашка не сливается
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kAccent.withValues(alpha: 0.6)),
        ),
        child: Text(text, style: TextStyle(color: Color.lerp(kAccent, Colors.white, 0.25), fontSize: 12, fontWeight: FontWeight.w700)),
      );

  Widget _planCard(_PlanInfo p, KColors k) {
    final eff = _st.effective;
    final mine = p.id == eff;
    // Купить нельзя: режим запуска, у юзера Бизнес, или это бесплатный тариф
    final canBuy = !_st.launchMode && !_st.isBusiness && p.id != 'free' && !mine;
    // Тот же тариф, но другой период (Pro: месяц ↔ год)
    final switchPeriod = !_st.launchMode && mine && p.yearly && Billing.supported && _st.source == 'play' &&
        _periodFor(p) != ((_st.playBasePlan ?? '').contains('year') ? 'year' : 'month');
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      highlight: mine,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(p.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (!_st.launchMode || p.id == 'free')
            Text(_price(p), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ]),
        if (!_st.launchMode && (_trialAvailable(p) || (p.yearly && _period == 'year'))) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            if (_trialAvailable(p)) _badge(tr('7 дней бесплатно')),
            if (p.yearly && _period == 'year') _badge(tr('−20% за год')),
          ]),
        ],
        const SizedBox(height: 8),
        for (final t in p.points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('✓  ', style: TextStyle(color: kAccent)),
              Expanded(child: Text(t)),
            ]),
          ),
        if (canBuy || switchPeriod) ...[
          const SizedBox(height: 10),
          ValueListenableBuilder<bool>(
            valueListenable: _billing.busy,
            builder: (_, busy, __) => SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy ? null : () => _buy(p),
                child: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(switchPeriod
                        ? (_period == 'year' ? tr('Перейти на оплату за год') : tr('Перейти на помесячную оплату'))
                        : _trialAvailable(p) && Billing.supported && eff == 'free'
                            ? tr('Попробовать 7 дней бесплатно')
                            : eff == 'free'
                                ? tr('Подключить {0}', [p.title])
                                : tr('Перейти на {0}', [p.title])),
              ),
            ),
          ),
        ],
        if (mine) Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Активен'), style: TextStyle(color: k.muted))),
      ]),
    );
  }

  // ---------- Бизнес (только сайт, Stripe) ----------

  String _bizError(String code) => switch (code) {
        'not_configured' => tr('Оплата Бизнеса ещё настраивается. Напиши в техподдержку — подключим вручную.'),
        'exists' => tr('У тебя уже есть подписка Бизнес. Измени количество мест в ней.'),
        'seats' => tr('Нужен хотя бы один директор. Исполнителей можно добавить только вместе с директором.'),
        'no_subscription' => tr('Подписка Бизнес не найдена. Обнови экран.'),
        'no_customer' => tr('Счетов пока нет — сначала оформи Бизнес.'),
        'network' => tr('Нет связи с сервером. Попробуй ещё раз.'),
        _ => tr('Не получилось связаться с платёжной системой. Попробуй ещё раз.'),
      };

  Widget _businessCard(KColors k) {
    final mine = _st.isBusiness;
    final biz = _st.business;
    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      highlight: mine,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('Бизнес'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (!_st.launchMode || mine)
            Text(
              _period == 'year'
                  ? tr('от {0} / год за место', [_usd(BusinessBilling.memberUsd * 12 * (1 - BusinessBilling.yearDiscount))])
                  : tr('от {0} / месяц за место', [_usd(BusinessBilling.memberUsd)]),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
        ]),
        if (_period == 'year' && !mine) ...[const SizedBox(height: 6), _badge(tr('−20% за год'))],
        const SizedBox(height: 8),
        for (final t in [
          tr('Автоматизация бизнеса: отделы, директора и сотрудники'),
          tr('Учёт рабочего времени, задачи и заявки на материалы'),
          tr('Место директора — {0} / мес, исполнителя — {1} / мес', [_usd(BusinessBilling.directorUsd), _usd(BusinessBilling.memberUsd)]),
          tr('Одна подписка на всю компанию — платит главный'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('✓  ', style: TextStyle(color: kAccent)),
              Expanded(child: Text(t)),
            ]),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _bizInfo,
            icon: const Icon(Icons.info_outline_rounded, size: 18),
            label: Text(tr('Подробнее')),
          ),
        ),
        if (kIsWeb && !_st.launchMode || kIsWeb && mine) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => _bizSheet(existing: mine && _st.plan == 'business_director' ? biz : null),
              child: Text(mine ? tr('Изменить количество мест') : tr('Оформить Бизнес')),
            ),
          ),
        ],
        if (mine) Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Активен'), style: TextStyle(color: k.muted))),
      ]),
    );
  }

  // «Подробнее» про Бизнес: кто платит, чем, за что и как отменить
  Future<void> _bizInfo() async {
    final d = _usd(BusinessBilling.directorUsd), m = _usd(BusinessBilling.memberUsd);
    final k = KColors.of(context);
    Widget sec(String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4),
            Text(body, style: TextStyle(color: k.muted, height: 1.4)),
          ]),
        );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85, maxWidth: 640),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
          Text(tr('Как устроен Бизнес'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          sec(tr('За что ты платишь'), tr('Kimaro берёт на себя рутину компании: отделы, директора и сотрудники, учёт рабочего времени по геолокации, задачи на день, неделю и месяц, заявки на материалы и расчёт зарплат. У каждого сотрудника свой ИИ-помощник и Kimaro Код.')),
          sec(tr('Сколько стоит'), tr('Оплата за места. Место директора — {0} в месяц: управление отделом, задачи, одобрение заявок, отчёты и умные модели для сложных задач. Место исполнителя — {1} в месяц: помощь ИИ в работе, отметка прихода и ухода, заявки на материалы. Исполнителя можно добавить, только когда в компании уже есть директор. При оплате за год — скидка 20%.', [d, m])),
          sec(tr('Кто платит'), tr('Одна подписка на всю компанию — её оформляет главный. Сотрудники ничего не платят: главный приглашает их по ссылке.')),
          sec(tr('Чем и как платишь'), tr('Банковской картой на сайте Kimaro через Stripe — международную платёжную систему. Данные карты вводятся на защищённой странице Stripe, Kimaro их не видит и не хранит. Деньги списываются автоматически раз в месяц или раз в год.')),
          sec(tr('Если людей стало больше или меньше'), tr('Количество мест меняется в любой момент кнопкой «Изменить количество мест». Сумма пересчитывается сразу: за новое место доплачиваешь только за оставшиеся дни, за убранное — остаток вернётся в следующем счёте.')),
          sec(tr('Как отменить'), tr('Кнопка «Счета и оплата» → отменить подписку. Бизнес работает до конца оплаченного периода, потом новых списаний не будет. Там же все счета и смена карты.')),
        ]),
      ),
    );
  }

  Future<void> _bizSheet({Map<String, dynamic>? existing}) async {
    if (existing == null && _st.isBusiness) return; // исполнитель места не меняет
    var directors = (existing?['directors'] as num?)?.toInt() ?? 1;
    var members = (existing?['members'] as num?)?.toInt() ?? 0;
    final period = existing == null ? _period : ((existing['interval'] as String?) ?? 'month');
    var busy = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        Widget counter(String label, String hint, int value, int min, void Function(int) onChange) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(hint, style: TextStyle(color: KColors.of(ctx).muted, fontSize: 12)),
                  ]),
                ),
                IconButton.filledTonal(onPressed: value > min ? () => set(() => onChange(value - 1)) : null, icon: const Icon(Icons.remove)),
                SizedBox(width: 40, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                IconButton.filledTonal(onPressed: value < 500 ? () => set(() => onChange(value + 1)) : null, icon: const Icon(Icons.add)),
              ]),
            );
        final sum = BusinessBilling.total(directors, members, period);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(existing == null ? tr('Оформить Бизнес') : tr('Места в компании'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              tr('Платит главный — за всю компанию. Директор управляет отделом, исполнитель работает в отделе и подключается только вместе с директором.'),
              style: TextStyle(color: KColors.of(ctx).muted),
            ),
            const SizedBox(height: 8),
            counter(tr('Директора'), tr('{0} / мес за место', [_usd(BusinessBilling.directorUsd)]), directors, 1, (v) => directors = v),
            counter(tr('Исполнители'), tr('{0} / мес за место', [_usd(BusinessBilling.memberUsd)]), members, 0, (v) => members = v),
            const Divider(height: 24),
            Row(children: [
              Text(period == 'year' ? tr('Итого за год') : tr('Итого в месяц'), style: const TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(_usd(sum), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kAccent)),
            ]),
            if (existing != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr('Доплата или возврат за остаток периода посчитаются автоматически.'), style: TextStyle(color: KColors.of(ctx).muted, fontSize: 12)),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (existing != null) {
                          // Главный подтверждает новую сумму
                          final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (d) => AlertDialog(
                              title: Text(tr('Подтвердить изменение?')),
                              content: Text(tr('Директоров: {0}, исполнителей: {1}. Новая сумма: {2}.', [directors, members, _usd(sum)])),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Отмена'))),
                                FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Подтвердить'))),
                              ],
                            ),
                          );
                          if (ok != true) return;
                        }
                        set(() => busy = true);
                        final err = existing == null
                            ? await BusinessBilling.checkout(directors: directors, members: members, period: period)
                            : await BusinessBilling.setSeats(directors: directors, members: members);
                        if (!ctx.mounted) return;
                        set(() => busy = false);
                        if (err != null) {
                          _snack(_bizError(err));
                        } else if (existing != null) {
                          Navigator.pop(ctx);
                          _snack(tr('Готово, места обновлены.'));
                        }
                      },
                child: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(existing == null ? tr('Перейти к оплате') : tr('Сохранить')),
              ),
            ),
          ]),
        );
      }),
    );
  }
}


/// Полупрозрачная «стеклянная» карточка: размытие того, что под ней, лёгкий светлый налёт и тонкая рамка.
/// highlight — оранжевая рамка (текущий тариф).
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.margin, this.highlight = false});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets? margin;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(22);
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [Colors.white.withValues(alpha: 0.11), Colors.white.withValues(alpha: 0.03)]
                    : [Colors.white.withValues(alpha: 0.75), Colors.white.withValues(alpha: 0.45)],
              ),
              border: Border.all(
                color: highlight ? kAccent : (dark ? Colors.white.withValues(alpha: 0.16) : Colors.black.withValues(alpha: 0.06)),
                width: highlight ? 1.6 : 1,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
