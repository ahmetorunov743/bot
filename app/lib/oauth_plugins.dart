// Этап 6.4: плагины Figma и Spotify (вход через их сайты) и Flutter (просто включить).
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';
import 'info_button.dart';
import 'main.dart';
import 'theme.dart';

Future<Map<String, dynamic>> _connect(String action, String plugin, [Map<String, dynamic> extra = const {}]) async {
  try {
    final r = await supa.functions.invoke('connect', body: {'action': action, 'plugin': plugin, ...extra});
    return Map<String, dynamic>.from(r.data as Map);
  } on FunctionException catch (e) {
    return e.details is Map ? Map<String, dynamic>.from(e.details as Map) : {'error': 'http'};
  } catch (_) {
    return {'error': 'network'};
  }
}

const _authHosts = {'figma': 'www.figma.com', 'spotify': 'accounts.spotify.com'};

class OAuthPluginTile extends StatefulWidget {
  const OAuthPluginTile({super.key, required this.plugin, required this.title, required this.icon, required this.color, required this.info, required this.pro});
  final String plugin, title, info;
  final IconData icon;
  final Color color;
  final bool pro;
  @override
  State<OAuthPluginTile> createState() => _OAuthPluginTileState();
}

class _OAuthPluginTileState extends State<OAuthPluginTile> with WidgetsBindingObserver {
  bool _loading = true, _busy = false, _connected = false, _enabled = false, _configured = true;
  String? _account;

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

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final d = await _connect('status', widget.plugin);
    if (!mounted) return;
    setState(() {
      _configured = d['configured'] != false;
      _connected = d['connected'] == true;
      _enabled = d['enabled'] == true;
      _account = d['account'] as String?;
      _loading = false;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _start() async {
    setState(() => _busy = true);
    final d = await _connect('start', widget.plugin, {'platform': kIsWeb ? 'web' : 'app'});
    final u = Uri.tryParse(d['url'] as String? ?? '');
    // Открываем только официальную страницу входа сервиса
    if (u == null || u.scheme != 'https' || u.host != _authHosts[widget.plugin]) {
      _snack(d['reply'] as String? ?? tr('Не получилось'));
    } else {
      await launchUrl(u, mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication, webOnlyWindowName: kIsWeb ? '_self' : null);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _toggle(bool v) async {
    setState(() => _enabled = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': widget.plugin, 'enabled': v});
    } catch (_) {
      setState(() => _enabled = !v);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    await _connect('disconnect', widget.plugin);
    await _load();
    if (mounted) {
      setState(() => _busy = false);
      _snack(tr('{0} отключён', [widget.title]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        leading: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(7)),
          child: Icon(widget.icon, size: 18, color: Colors.white),
        ),
        title: Row(children: [Flexible(child: Text(widget.title)), InfoButton(widget.title, widget.info, size: 18)]),
        subtitle: Text(
          _loading ? '…' : !_configured ? tr('скоро') : _connected ? (_account ?? tr('Подключён')) : tr('Не подключён'),
          style: TextStyle(color: k.muted),
          overflow: TextOverflow.ellipsis,
        ),
        trailing: !widget.pro
            ? Icon(Icons.lock_outline, color: k.muted)
            : !_configured
                ? null
                : _connected
                    ? Switch(value: _enabled, onChanged: _busy ? null : _toggle)
                    : FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(110, 36)),
                        onPressed: (_busy || _loading) ? null : _start,
                        child: Text(tr('Подключить'), style: const TextStyle(fontSize: 14)),
                      ),
      ),
      if (_connected && widget.pro)
        IosTile(icon: Icons.link_off, color: Colors.redAccent, title: tr('Отключить {0}', [widget.title]), danger: true, onTap: _busy ? null : _disconnect),
    ]);
  }
}

/// Flutter: подключать нечего — просто включить режим разработчика в чате
class FlutterPluginTile extends StatefulWidget {
  const FlutterPluginTile({super.key, required this.pro});
  final bool pro;
  @override
  State<FlutterPluginTile> createState() => _FlutterPluginTileState();
}

class _FlutterPluginTileState extends State<FlutterPluginTile> {
  bool _on = false, _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supa.from('user_plugins').select('enabled').eq('user_id', supa.auth.currentUser!.id).eq('plugin', 'flutter').maybeSingle();
      if (mounted) setState(() => _on = r?['enabled'] == true);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggle(bool v) async {
    setState(() => _on = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': 'flutter', 'enabled': v});
    } catch (_) {
      if (mounted) {
        setState(() => _on = !v);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Не сохранилось'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return ListTile(
      leading: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: const Color(0xFF02569B), borderRadius: BorderRadius.circular(7)),
        child: const Icon(Icons.flutter_dash, size: 18, color: Colors.white),
      ),
      title: Row(children: [
        const Flexible(child: Text('Flutter')),
        InfoButton('Flutter',
            tr('Помощник по разработке приложений на Flutter: разбирает ошибки, подсказывает пакеты, пишет экраны и логику. Перед советом проверяет пакет на pub.dev: свежую версию и оценку.'),
            size: 18),
      ]),
      subtitle: Text(_on ? tr('Включён') : tr('Выключен'), style: TextStyle(color: k.muted)),
      trailing: !widget.pro ? Icon(Icons.lock_outline, color: k.muted) : Switch(value: _on, onChanged: _loading ? null : _toggle),
    );
  }
}
