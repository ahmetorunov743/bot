import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'billing.dart';
import 'main.dart';
import 'support.dart';
import 'theme.dart';
import 'i18n.dart';

class _PlanInfo {
  const _PlanInfo(this.id, this.title, this.price, this.tokens, this.points, {this.yearly = false, this.trial = false});
  final String id;
  final String title;
  final String price; // запасная цена, если Google Play не ответил
  final int tokens;
  final List<String> points;
  final bool yearly; // есть годовая со скидкой 20%
  final bool trial; // есть 3 дня бесплатно
}

List<_PlanInfo> get _plans => [
  _PlanInfo('free', 'Free', tr('Бесплатно'), 0, [
    tr('30 сообщений в день'),
    tr('Звонки и озвучка — в пределах дневного лимита'),
    tr('Простые файлы: PDF, HTML, CSS, PHP'),
  ]),
  _PlanInfo('plus', 'Plus', tr('\$7.5 / месяц'), 1000000, [
    tr('1 000 000 токенов в месяц, без дневных лимитов'),
    tr('Думает дольше и отвечает подробнее и увереннее'),
    tr('Файлы, PDF, небольшие сайты — для себя и по кайфу'),
    tr('Звонки и живая озвучка'),
  ], trial: true),
  _PlanInfo('pro', 'Pro', tr('\$20 / месяц'), 6000000, [
    tr('6 000 000 токенов в месяц — работает без остановок'),
    tr('Самая умная модель'),
    tr('Длинные звонки, файлы, сайты, код'),
    tr('Запас общий: много звонишь — меньше остаётся на файлы, и наоборот'),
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
  int _used = 0;
  int _voiceSec = 0;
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
    final uid = supa.auth.currentUser!.id;
    try {
      final st = await Billing.loadState();
      final now = DateTime.now();
      final month = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
      final u = await supa.from('plan_usage').select('tokens, voice_seconds').eq('user_id', uid).eq('month', month).maybeSingle();
      if (!mounted) return;
      setState(() {
        _st = st;
        _used = (u?['tokens'] as num?)?.toInt() ?? 0;
        _voiceSec = (u?['voice_seconds'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fmt(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () async {
                await _billing.sync();
                await _load();
              },
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (_st.launchMode) _launchBanner(k),
                _currentCard(k, current),
                const SizedBox(height: 16),
                if (!_st.launchMode) ...[
                  _periodSwitch(),
                  const SizedBox(height: 12),
                ],
                for (final p in _plans) _planCard(p, k),
                if (showBusiness) _businessCard(k),
                const SizedBox(height: 8),
                Text(
                  tr('Токены — общий запас на всё: переписку, файлы, звонки и озвучку. Минута звонка расходует примерно 10 000 токенов, обычное сообщение — от 1 000 до 10 000. Подробно — в «Условиях использования».{0}', [
                    Billing.supported
                        ? '\n\n${tr('Оплата через Google Play. Подписка продлевается сама, отменить можно в любой момент: Google Play → Платежи и подписки → Подписки. Пробный период — 3 дня, отменишь до конца — ничего не спишется.')}'
                        : ''
                  ]),
                  style: TextStyle(color: k.muted, fontSize: 13),
                ),
              ]),
            ),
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

  Widget _currentCard(KColors k, _PlanInfo current) {
    final eff = _st.effective;
    final isPlay = _st.source == 'play' && _st.plan != 'free';
    final biz = _st.business;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(18)),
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
        if (current.tokens > 0 && !_st.isBusiness) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                value: (_used / current.tokens).clamp(0.0, 1.0), minHeight: 10, color: kAccent, backgroundColor: Theme.of(context).scaffoldBackgroundColor),
          ),
          const SizedBox(height: 8),
          Text(tr('Потрачено {0} из {1} токенов', [_fmt(_used), _fmt(current.tokens)]), style: TextStyle(color: k.muted)),
          Text(tr('Звонки в этом месяце: {0} мин', [(_voiceSec / 60).round()]), style: TextStyle(color: k.muted)),
          Text(tr('Запас обновляется 1-го числа'), style: TextStyle(color: k.muted, fontSize: 12)),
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
        decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: const TextStyle(color: kAccent, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  Widget _planCard(_PlanInfo p, KColors k) {
    final eff = _st.effective;
    final mine = p.id == eff;
    // Купить нельзя: режим запуска, у юзера Бизнес, или это бесплатный тариф
    final canBuy = !_st.launchMode && !_st.isBusiness && p.id != 'free' && !mine;
    // Тот же тариф, но другой период (Pro: месяц ↔ год)
    final switchPeriod = !_st.launchMode && mine && p.yearly && Billing.supported && _st.source == 'play' &&
        _periodFor(p) != ((_st.playBasePlan ?? '').contains('year') ? 'year' : 'month');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: mine ? kAccent : Colors.transparent, width: 2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(p.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (!_st.launchMode || p.id == 'free')
            Text(_price(p), style: const TextStyle(fontWeight: FontWeight.w600, color: kAccent)),
        ]),
        if (!_st.launchMode && (_trialAvailable(p) || (p.yearly && _period == 'year'))) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            if (_trialAvailable(p)) _badge(tr('3 дня бесплатно')),
            if (p.yearly && _period == 'year') _badge(tr('−20% за год')),
          ]),
        ],
        const SizedBox(height: 8),
        for (final t in p.points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('✓  ', style: TextStyle(color: kAccent)),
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
                            ? tr('Попробовать 3 дня бесплатно')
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
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: mine ? kAccent : Colors.transparent, width: 2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('Бизнес'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Spacer(),
          if (!_st.launchMode || mine)
            Text(
              _period == 'year'
                  ? tr('от {0} / год за место', [_usd(BusinessBilling.memberUsd * 12 * (1 - BusinessBilling.yearDiscount))])
                  : tr('от {0} / месяц за место', [_usd(BusinessBilling.memberUsd)]),
              style: const TextStyle(fontWeight: FontWeight.w600, color: kAccent),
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
              const Text('✓  ', style: TextStyle(color: kAccent)),
              Expanded(child: Text(t)),
            ]),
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
              Text(_usd(sum), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kAccent)),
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
