import 'package:flutter/material.dart';

import 'glass.dart';
import 'i18n.dart';
import 'main.dart';
import 'theme.dart';

/// Вызов серверной админки. Права проверяет сервер (таблица admins), приложение только показывает кнопки.
Future<Map<String, dynamic>> adminCall(String action, [Map<String, dynamic> args = const {}]) async {
  try {
    final r = await supa.functions.invoke('admin', body: {'action': action, ...args}).timeout(const Duration(seconds: 20));
    return r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{};
  } catch (_) {
    return {'error': 'forbidden'};
  }
}

/// Админ ли текущий пользователь (спрашиваем сервер один раз за сессию)
Future<bool>? _isAdmin;
Future<bool> isAdmin() => _isAdmin ??= adminCall('me').then((r) => r['ok'] == true);
void resetAdminCache() => _isAdmin = null;

/// Экран владельца: тестовый тариф (проверить приложение глазами любого клиента) и сводка.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  String? _plan;
  Map<String, dynamic>? _stats;
  bool _busy = false;

  static const _plans = [
    ('free', 'Free'),
    ('plus', 'Plus'),
    ('pro', 'Pro'),
    ('business_director', 'Бизнес — директор'),
    ('business_member', 'Бизнес — исполнитель'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = await adminCall('me');
    final st = await adminCall('stats');
    if (!mounted) return;
    setState(() {
      _plan = me['plan'] as String?;
      _stats = st['error'] == null ? st : null;
    });
  }

  Future<void> _setPlan(String p) async {
    setState(() => _busy = true);
    final r = await adminCall('set_my_plan', {'plan': p});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r['ok'] == true) _plan = p;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r['ok'] == true ? tr('Тариф переключён. Открой чат заново, чтобы увидеть изменения.') : tr('Не получилось')),
    ));
  }

  Future<void> _setLaunch(bool on) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => GlassDialog(
        title: Text(on ? tr('Включить режим запуска?') : tr('Выключить режим запуска?')),
        content: Text(on
            ? tr('Все пользователи без подписки получат Plus бесплатно, оплата скроется.')
            : tr('Бесплатный Plus для всех закончится, включатся платные тарифы.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.of(d).pop(true), child: Text(tr('Да'))),
        ],
      ),
    );
    if (ok != true) return;
    final r = await adminCall('set_launch', {'on': on});
    if (r['ok'] == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final s = _stats;
    Widget stat(String label, Object? v) => ListTile(
          dense: true,
          title: Text(label),
          trailing: Text('${v ?? '—'}', style: TextStyle(color: kAccent, fontWeight: FontWeight.w700, fontSize: 15)),
        );
    return Scaffold(
      appBar: AppBar(title: Text(tr('Админ'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: ListView(padding: const EdgeInsets.only(top: 8, bottom: 32), children: [
        IosSection(
          header: tr('Мой тестовый тариф'),
          footer: tr('Переключай и смотри приложение глазами любого клиента. Меняется только твой аккаунт.'),
          children: [
            for (final (id, label) in _plans)
              ListTile(
                enabled: !_busy,
                onTap: () => _setPlan(id),
                title: Text(tr(label), style: const TextStyle(fontSize: 16)),
                trailing: _plan == id ? Icon(Icons.check, color: kAccent) : null,
              ),
          ],
        ),
        if (s != null) ...[
          IosSection(header: tr('Режим запуска'), children: [
            SwitchListTile(
              value: s['launch_mode'] == true,
              onChanged: _setLaunch,
              title: Text(tr('Plus бесплатно для всех')),
            ),
          ]),
          IosSection(header: tr('Сводка'), children: [
            stat(tr('Пользователей'), s['users']),
            stat(tr('Новых за 7 дней'), s['users_7d']),
            stat('Plus', s['plus']),
            stat('Pro', s['pro']),
            stat(tr('Сообщений сегодня'), s['messages_today']),
            stat(tr('Новых жалоб'), s['reports_new']),
            stat(tr('Заблокировано'), s['banned']),
          ]),
          IosSection(
            header: tr('Ключи сервисов'),
            footer: tr('Только «вставлен / нет». Сами ключи сервер никогда не отдаёт.'),
            children: [
              for (final e in ((s['services'] as Map?) ?? {}).entries)
                ListTile(
                  dense: true,
                  title: Text('${e.key}'),
                  trailing: Icon(e.value == true ? Icons.check_circle_outline : Icons.remove_circle_outline,
                      color: e.value == true ? kAccent : k.muted),
                ),
            ],
          ),
        ] else
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
      ]),
    );
  }
}
