import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'billing.dart';
import 'i18n.dart';
import 'theme.dart';

/// За сутки до конца пробного периода: «Оставить подписку или отменить?».
/// Google Play сам спишет оплату после пробного; отменить можно только в Google Play — кнопка ведёт туда.
class TrialReminder extends StatefulWidget {
  const TrialReminder({super.key, this.state});

  /// Уже загруженное состояние (экран подписки); null — загрузим сами
  final BillingState? state;

  static bool endingSoon(BillingState s) {
    final u = s.until;
    if (!s.trial || s.autoRenewing == false || u == null) return false;
    final left = u.difference(DateTime.now());
    return left > Duration.zero && left <= const Duration(hours: 24);
  }

  @override
  State<TrialReminder> createState() => _TrialReminderState();
}

class _TrialReminderState extends State<TrialReminder> {
  BillingState? _st;
  bool _hidden = true;

  String _key(BillingState s) => 'trial_kept_${s.until?.toIso8601String()}';

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(TrialReminder old) {
    super.didUpdateWidget(old);
    if (widget.state != old.state) _init();
  }

  Future<void> _init() async {
    try {
      final s = widget.state ?? await Billing.loadState();
      if (!TrialReminder.endingSoon(s)) {
        if (mounted) setState(() => _hidden = true);
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final kept = prefs.getBool(_key(s)) ?? false;
      if (mounted) setState(() {
        _st = s;
        _hidden = kept;
      });
    } catch (_) {/* нет сети — просто не показываем */}
  }

  Future<void> _keep() async {
    final s = _st;
    setState(() => _hidden = true);
    if (s == null) return;
    try {
      (await SharedPreferences.getInstance()).setBool(_key(s), true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = _st;
    if (_hidden || s == null) return const SizedBox.shrink();
    final k = KColors.of(context);
    final u = s.until!.toLocal();
    final when = '${u.day.toString().padLeft(2, '0')}.${u.month.toString().padLeft(2, '0')} ${u.hour.toString().padLeft(2, '0')}:${u.minute.toString().padLeft(2, '0')}';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Пробный период заканчивается {0}', [when]), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(tr('Потом Google Play спишет оплату и подписка продолжится. Оставить подписку?'), style: TextStyle(color: k.muted, fontSize: 13)),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(
            onPressed: () => Billing.instance.manage(productId: s.playProduct),
            child: Text(tr('Отменить')),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _keep,
            style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black, minimumSize: const Size(0, 40)),
            child: Text(tr('Оставить')),
          ),
        ]),
      ]),
    );
  }
}
