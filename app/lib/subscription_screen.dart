import 'package:flutter/material.dart';

import 'main.dart';
import 'support.dart';
import 'theme.dart';

class _PlanInfo {
  const _PlanInfo(this.id, this.title, this.price, this.tokens, this.points);
  final String id;
  final String title;
  final String price;
  final int tokens;
  final List<String> points;
}

const _plans = [
  _PlanInfo('free', 'Free', 'Бесплатно', 0, [
    '30 сообщений в день',
    'Звонки и озвучка — в пределах дневного лимита',
    'Простые файлы: PDF, HTML, CSS, PHP',
  ]),
  _PlanInfo('plus', 'Plus', '\$5 / месяц', 1000000, [
    '1 000 000 токенов в месяц, без дневных лимитов',
    'Думает дольше и отвечает подробнее и увереннее',
    'Файлы, PDF, небольшие сайты — для себя и по кайфу',
    'Звонки и живая озвучка',
  ]),
  _PlanInfo('pro', 'Pro', '\$20 / месяц', 6000000, [
    '6 000 000 токенов в месяц — работает без остановок',
    'Самая умная модель',
    'Длинные звонки, файлы, сайты, код',
    'Запас общий: много звонишь — меньше остаётся на файлы, и наоборот',
  ]),
];

/// Подписка: текущий тариф, расход за месяц и тарифы.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  String _plan = 'free';
  DateTime? _until;
  int _used = 0;
  int _voiceSec = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = supa.auth.currentUser!.id;
    try {
      final p = await supa.from('profiles').select('plan, plan_until, is_premium').eq('id', uid).maybeSingle();
      final now = DateTime.now();
      final month = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
      final u = await supa.from('plan_usage').select('tokens, voice_seconds').eq('user_id', uid).eq('month', month).maybeSingle();
      var plan = (p?['plan'] as String?) ?? 'free';
      final until = DateTime.tryParse((p?['plan_until'] as String?) ?? '');
      if (until != null && until.isBefore(now)) plan = 'free';
      if (plan == 'free' && p?['is_premium'] == true) plan = 'pro';
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _until = until;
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

  void _buy(_PlanInfo p) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Подписка ${p.title}'),
        content: const Text(
            'Онлайн-оплату подключаем прямо сейчас. Пока оформить подписку можно через техподдержку: напиши, какой тариф хочешь, и мы подскажем, как оплатить.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Позже')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              showSupportSheet(context, category: 'payment');
            },
            child: const Text('Написать'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final current = _plans.firstWhere((p) => p.id == _plan, orElse: () => _plans.first);
    return Scaffold(
      appBar: AppBar(title: const Text('Подписка', style: TextStyle(fontWeight: FontWeight.w600))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Твой тариф: ${current.title}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  if (_until != null && _plan != 'free')
                    Text('до ${_until!.day.toString().padLeft(2, '0')}.${_until!.month.toString().padLeft(2, '0')}.${_until!.year}',
                        style: TextStyle(color: k.muted)),
                  if (current.tokens > 0) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                          value: (_used / current.tokens).clamp(0.0, 1.0), minHeight: 10, color: kAccent, backgroundColor: Theme.of(context).scaffoldBackgroundColor),
                    ),
                    const SizedBox(height: 8),
                    Text('Потрачено ${_fmt(_used)} из ${_fmt(current.tokens)} токенов', style: TextStyle(color: k.muted)),
                    Text('Звонки в этом месяце: ${(_voiceSec / 60).round()} мин', style: TextStyle(color: k.muted)),
                    Text('Запас обновляется 1-го числа', style: TextStyle(color: k.muted, fontSize: 12)),
                  ],
                ]),
              ),
              const SizedBox(height: 16),
              for (final p in _plans) _planCard(p, k),
              const SizedBox(height: 8),
              Text(
                'Токены — общий запас на всё: переписку, файлы, звонки и озвучку. Минута звонка расходует примерно '
                '10 000 токенов, обычное сообщение — от 1 000 до 10 000. Подробно — в «Условиях использования».',
                style: TextStyle(color: k.muted, fontSize: 13),
              ),
            ]),
    );
  }

  Widget _planCard(_PlanInfo p, KColors k) {
    final mine = p.id == _plan;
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
          Text(p.price, style: const TextStyle(fontWeight: FontWeight.w600, color: kAccent)),
        ]),
        const SizedBox(height: 8),
        for (final t in p.points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('✓  ', style: TextStyle(color: kAccent)),
              Expanded(child: Text(t)),
            ]),
          ),
        if (p.id != 'free' && !mine) ...[
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: () => _buy(p), child: Text('Подключить ${p.title}'))),
        ],
        if (mine) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Активен', style: TextStyle(color: k.muted))),
      ]),
    );
  }
}
