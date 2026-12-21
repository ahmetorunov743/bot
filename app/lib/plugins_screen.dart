import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'billing.dart';
import 'drive_plugin.dart';
import 'oauth_plugins.dart';
import 'email_plugin.dart';
import 'info_button.dart';
import 'main.dart';
import 'plugin_actions.dart';
import 'subscription_screen.dart';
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
  bool _pro = false;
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
      final st = await Billing.loadState();
      final res = await supa.functions.invoke('github', body: {'action': 'status'});
      final d = res.data as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _pro = const {'pro', 'business_director', 'business_member'}.contains(st.effective);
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

  Widget _icon(IconData i, Color c) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(7)),
        child: Icon(i, size: 18, color: Colors.white),
      );

  Widget _github(KColors k) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: _icon(Icons.code, const Color(0xFF24292F)),
          title: Row(children: [
            const Text('GitHub'),
            InfoButton('GitHub', tr('Kimaro читает твои репозитории, файлы и issues, предлагает правки кода, открывает pull request и issues. Любое изменение — только после твоего «да», и никогда прямо в главную ветку.'), size: 18),
          ]),
          subtitle: Text(
            !_configured ? tr('Скоро') : (_connected ? tr('Подключён{0}', [_login != null ? ' как @$_login' : '']) : tr('Не подключён')),
            style: TextStyle(color: k.muted),
          ),
          trailing: !_pro
              ? Icon(Icons.lock_outline, color: k.muted)
              : _connected
                  ? Switch(value: _enabled, onChanged: _busy ? null : _toggle)
                  : FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(110, 36)),
                      onPressed: (_busy || !_configured) ? null : _connect,
                      child: Text(tr('Подключить'), style: const TextStyle(fontSize: 14)),
                    ),
        ),
        if (_connected && _pro)
          IosTile(icon: Icons.link_off, color: Colors.redAccent, title: tr('Отключить GitHub'), danger: true, onTap: _busy ? null : _disconnect),
      ]);

  Widget _soon(KColors k, IconData icon, Color color, String title, String info) => ListTile(
        leading: _icon(icon, color),
        title: Row(children: [Flexible(child: Text(title)), InfoButton(title, info, size: 18)]),
        subtitle: Text(tr('Скоро — в следующем обновлении'), style: TextStyle(color: k.muted)),
        trailing: _pro ? null : Icon(Icons.lock_outline, color: k.muted),
      );

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Плагины'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(top: 8), children: [
                if (!_pro)
                  Container(
                    margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: kAccent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      Icon(Icons.lock_outline, color: kAccent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(tr('Плагины доступны в Pro и Бизнесе.'))),
                      TextButton(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
                        child: Text(tr('Посмотреть Pro')),
                      ),
                    ]),
                  ),
                IosSection(
                  header: tr('Закреплённые'),
                  footer: tr('Перед изменением в GitHub, отправкой письма, новым файлом на Диске или плейлистом Kimaro показывает, что именно сделает, и ждёт твоего «да».'),
                  children: [
                    _github(k),
                    FlutterPluginTile(pro: _pro),
                    EmailPluginTile(pro: _pro),
                    _soon(k, Icons.directions_car_filled, const Color(0xFF34C759), tr('Диагностика машин'),
                        tr('Разбор кодов ошибок и симптомов машины или мотоцикла. На Android можно подключить Bluetooth-адаптер OBD2 (ELM327): прочитать и сбросить ошибки, смотреть датчики.')),
                  ],
                ),
                IosSection(header: tr('Работа'), children: [
                  DrivePluginTile(pro: _pro),
                ]),
                IosSection(header: tr('Дизайн'), children: [
                  OAuthPluginTile(
                      plugin: 'figma',
                      title: 'Figma',
                      icon: Icons.design_services,
                      color: const Color(0xFFA259FF),
                      pro: _pro,
                      info: tr('Kimaro смотрит твои макеты в Figma: структуру, цвета, тексты — и помогает перенести дизайн в код. Только чтение: в Figma он ничего не меняет.')),
                ]),
                IosSection(header: tr('Музыка'), children: [
                  OAuthPluginTile(
                      plugin: 'spotify',
                      title: 'Spotify',
                      icon: Icons.music_note_rounded,
                      color: const Color(0xFF1DB954),
                      pro: _pro,
                      info: tr('Плейлисты, поиск музыки и управление воспроизведением. Управлять плеером можно только с Spotify Premium. Новый плейлист или изменения — только после твоего «да». Музыку Kimaro не скачивает.')),
                ]),
                IosSection(children: [
                  IosTile(
                    icon: Icons.history,
                    color: const Color(0xFF8E8E93),
                    title: tr('Журнал действий'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ActionsJournalScreen())),
                  ),
                ]),
              ]),
            ),
    );
  }
}
