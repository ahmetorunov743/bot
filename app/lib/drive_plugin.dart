// Этап 6.3: плагин «Google Диск» (права drive.file — только выбранные файлы) + файлы компании для Бизнеса.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';
import 'info_button.dart';
import 'main.dart';
import 'theme.dart';

const _site = 'https://ahmetorunov743.github.io/bot/';

Future<Map<String, dynamic>> _drive(String action, [Map<String, dynamic> extra = const {}]) async {
  try {
    final r = await supa.functions.invoke('drive', body: {'action': action, ...extra});
    return Map<String, dynamic>.from(r.data as Map);
  } on FunctionException catch (e) {
    return e.details is Map ? Map<String, dynamic>.from(e.details as Map) : {'error': 'http'};
  } catch (_) {
    return {'error': 'network'};
  }
}

// Открываем только свои адреса: вход Google и страницу выбора файлов на нашем сайте
Future<bool> _openSafe(String? url, String host) async {
  final u = Uri.tryParse(url ?? '');
  if (u == null || u.scheme != 'https' || u.host != host) return false;
  return launchUrl(u, mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication, webOnlyWindowName: kIsWeb ? '_self' : null);
}

Future<String?> openDrivePicker({bool company = false}) async {
  final d = await _drive('pick_link', {if (company) 'company': true});
  final url = d['url'] as String?;
  if (url == null || !url.startsWith(_site)) return d['reply'] as String? ?? tr('Не получилось');
  final u = Uri.parse(url);
  final ok = await launchUrl(u, mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication, webOnlyWindowName: kIsWeb ? '_blank' : null);
  return ok ? null : tr('Не получилось');
}

class DrivePluginTile extends StatefulWidget {
  const DrivePluginTile({super.key, required this.pro});
  final bool pro;
  @override
  State<DrivePluginTile> createState() => _DrivePluginTileState();
}

class _DrivePluginTileState extends State<DrivePluginTile> with WidgetsBindingObserver {
  bool _loading = true, _busy = false, _connected = false, _enabled = false, _configured = true;
  String? _email;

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

  // Вернулись из браузера после входа Google — обновляем статус
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final d = await _drive('status');
    if (!mounted) return;
    setState(() {
      _configured = d['configured'] != false;
      _connected = d['connected'] == true;
      _enabled = d['enabled'] == true;
      _email = d['email'] as String?;
      _loading = false;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _connect() async {
    setState(() => _busy = true);
    final d = await _drive('start', {'platform': kIsWeb ? 'web' : 'app'});
    if (!await _openSafe(d['url'] as String?, 'accounts.google.com')) _snack(d['reply'] as String? ?? tr('Не получилось'));
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pick() async {
    final err = await openDrivePicker();
    if (err != null) _snack(err);
  }

  Future<void> _toggle(bool v) async {
    setState(() => _enabled = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': 'drive', 'enabled': v});
    } catch (_) {
      setState(() => _enabled = !v);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    await _drive('disconnect');
    await _load();
    if (mounted) {
      setState(() => _busy = false);
      _snack(tr('Google Диск отключён, доступ отозван'));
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
          decoration: BoxDecoration(color: const Color(0xFF1FA463), borderRadius: BorderRadius.circular(7)),
          child: const Icon(Icons.add_to_drive, size: 18, color: Colors.white),
        ),
        title: Row(children: [
          Flexible(child: Text(tr('Google Диск'))),
          InfoButton(tr('Google Диск'),
              tr('Kimaro работает только с файлами, которые ты сам выберешь на Google Диске: читает, ищет и создаёт документы. Остальной Диск он не видит. Новый файл создаётся только после твоего «да».'),
              size: 18),
        ]),
        subtitle: Text(
          _loading ? '…' : !_configured ? tr('скоро') : _connected ? (_email ?? tr('Подключён')) : tr('Не подключён'),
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
                        onPressed: (_busy || _loading) ? null : _connect,
                        child: Text(tr('Подключить'), style: const TextStyle(fontSize: 14)),
                      ),
      ),
      if (_connected && widget.pro) ...[
        IosTile(icon: Icons.folder_open, color: const Color(0xFF1FA463), title: tr('Выбрать файлы'), onTap: _busy ? null : _pick),
        IosTile(icon: Icons.link_off, color: Colors.redAccent, title: tr('Отключить Google Диск'), danger: true, onTap: _busy ? null : _disconnect),
      ],
    ]);
  }
}

// Бизнес: список файлов компании на Диске главного. Сотрудники ищут только по нему.
class CompanyDriveSection extends StatefulWidget {
  const CompanyDriveSection({super.key});
  @override
  State<CompanyDriveSection> createState() => _CompanyDriveSectionState();
}

class _CompanyDriveSectionState extends State<CompanyDriveSection> with WidgetsBindingObserver {
  bool _loading = true, _owner = true, _connected = false;
  List<Map<String, dynamic>> _files = [];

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
    final st = await _drive('status');
    final f = await _drive('company_files');
    if (!mounted) return;
    setState(() {
      _connected = st['connected'] == true;
      _owner = f['error'] != 'forbidden';
      _files = ((f['files'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      _loading = false;
    });
  }

  Future<void> _remove(String id) async {
    final r = await _drive('company_remove', {'id': id});
    if (!mounted) return;
    setState(() => _files = ((r['files'] as List?) ?? _files).map((e) => Map<String, dynamic>.from(e as Map)).toList());
  }

  @override
  Widget build(BuildContext context) {
    final c = KColors.of(context);
    if (_loading) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    if (!_owner) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(tr('Файлы компании на Google Диске выбирает главный компании.'), style: TextStyle(color: c.muted)),
      );
    }
    return IosSection(
      header: tr('Файлы компании на Google Диске'),
      footer: tr('Kimaro ищет данные о клиентах и сотрудниках только в этих файлах. Твои личные файлы сотрудники не увидят.'),
      children: [
        if (!_connected)
          ListTile(
            leading: Icon(Icons.info_outline, color: c.muted),
            title: Text(tr('Сначала подключи Google Диск: Плагины → Google Диск.')),
          )
        else ...[
          for (final f in _files)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(f['name'] as String? ?? '', overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: tr('Убрать'),
                icon: const Icon(Icons.close),
                onPressed: () => _remove(f['id'] as String),
              ),
            ),
          IosTile(
            icon: Icons.add,
            color: const Color(0xFF1FA463),
            title: tr('Добавить файлы с Диска'),
            onTap: () async {
              final err = await openDrivePicker(company: true);
              if (err != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
            },
          ),
        ],
      ],
    );
  }
}
