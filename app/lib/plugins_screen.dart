import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart';
import 'theme.dart';
import 'i18n.dart';

/// Плагины: юзер сам включает/выключает. Модель получает только включённые.
class PluginsScreen extends StatefulWidget {
  const PluginsScreen({super.key});

  @override
  State<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends State<PluginsScreen> with WidgetsBindingObserver {
  bool _loading = true;
  bool _busy = false;
  bool _configured = false;
  bool _connected = false;
  bool _enabled = false;
  String? _login;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Вернулись из браузера после входа в GitHub — обновим статус
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final res = await supa.functions.invoke('github', body: {'action': 'status'});
      final d = res.data as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _configured = d['configured'] == true;
        _connected = d['connected'] == true;
        _enabled = d['enabled'] == true;
        _login = d['login'] as String?;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      final res = await supa.functions.invoke('github', body: {'action': 'start'});
      final url = (res.data as Map)['url'] as String?;
      // Открываем только настоящий адрес GitHub
      final uri = url == null ? null : Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') throw Exception('bad url');
      await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: kIsWeb ? '_self' : null);
    } on FunctionException catch (e) {
      final d = e.details;
      _snack(d is Map && d['reply'] is String ? d['reply'] as String : tr('Не получилось начать подключение'));
    } catch (_) {
      _snack(tr('Не получилось начать подключение'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(bool v) async {
    setState(() => _enabled = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': 'github', 'enabled': v});
    } catch (_) {
      setState(() => _enabled = !v);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await supa.functions.invoke('github', body: {'action': 'disconnect'});
      await _load();
      _snack(tr('GitHub отключён, токен удалён'));
    } catch (_) {
      _snack(tr('Не получилось отключить'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Плагины'), style: TextStyle(fontWeight: FontWeight.w600))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(top: 8), children: [
                IosSection(
                  header: tr('Разработка'),
                  footer: _connected
                      ? tr('Кореш может читать твои репозитории, файлы и issues. Любые изменения (коммит, PR) — только после твоего «да» в чате, и никогда прямо в main.')
                      : tr('Подключи GitHub, чтобы Кореш смотрел твой код, искал по репозиториям и читал issues.'),
                  children: [
                    ListTile(
                      leading: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: const Color(0xFF24292F), borderRadius: BorderRadius.circular(7)),
                        child: const Icon(Icons.code, size: 18, color: Colors.white),
                      ),
                      title: const Text('GitHub'),
                      subtitle: Text(
                        !_configured ? tr('Скоро') : (_connected ? tr('Подключён{0}', [_login != null ? ' как @$_login' : '']) : tr('Не подключён')),
                        style: TextStyle(color: k.muted),
                      ),
                      trailing: _connected
                          ? Switch(value: _enabled, onChanged: _busy ? null : _toggle)
                          : FilledButton(
                              style: FilledButton.styleFrom(minimumSize: const Size(110, 36)),
                              onPressed: (_busy || !_configured) ? null : _connect,
                              child: Text(tr('Подключить'), style: TextStyle(fontSize: 14)),
                            ),
                    ),
                    if (_connected)
                      IosTile(icon: Icons.link_off, color: Colors.redAccent, title: tr('Отключить GitHub'), danger: true, onTap: _busy ? null : _disconnect),
                  ],
                ),
                IosSection(header: tr('Скоро'), children: [
                  IosTile(icon: Icons.search, color: const Color(0xFF007AFF), title: tr('Поиск в интернете'), subtitle: tr('В разработке')),
                  IosTile(icon: Icons.calendar_month, color: const Color(0xFFFF9500), title: tr('Календарь'), subtitle: tr('В разработке')),
                ]),
              ]),
            ),
    );
  }
}
