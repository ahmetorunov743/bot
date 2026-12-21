import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'business_screen.dart';
import 'i18n.dart';
import 'info_button.dart';
import 'local_folder.dart';
import 'main.dart' show supa;
import 'theme.dart';

// Этап 4.4: где компания хранит данные о клиентах и сотрудниках.
// «Локально»: папку выбирают на сайте Kimaro в Chrome на компьютере компании.
// Пока вкладка открыта, бот может искать в этой папке (только найденные строки уходят в чат).

/// Вкладка Kimaro, которая держит папку компании и отвечает боту.
class CompanyHost {
  static const _key = 'kimaro_host_company';
  static RealtimeChannel? _ch;
  static Timer? _timer;
  static String? _company;

  /// При запуске сайта: если на этом компьютере уже выбрана папка — снова на связи.
  static Future<void> resume() async {
    if (!kIsWeb) return;
    try {
      final id = (await SharedPreferences.getInstance()).getString(_key);
      if (id != null && supa.auth.currentSession != null) await start(id);
    } catch (_) {}
  }

  static Future<void> start(String companyId) async {
    if (!kIsWeb || !folderSupported() || _company == companyId) return;
    await stop();
    _company = companyId;
    (await SharedPreferences.getInstance()).setString(_key, companyId);
    _ch = supa
        .channel('bizfiles:$companyId', opts: const RealtimeChannelConfig(private: true))
        .onBroadcast(event: 'ask', callback: _onAsk)
        .subscribe();
    unawaited(_beat());
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _beat());
  }

  static Future<void> stop({bool forget = false}) async {
    _timer?.cancel();
    _timer = null;
    final ch = _ch;
    _ch = null;
    _company = null;
    if (ch != null) await supa.removeChannel(ch);
    if (forget) {
      (await SharedPreferences.getInstance()).remove(_key);
      await forgetFolder();
    }
  }

  static Future<void> _beat() async {
    if ((await folderState()).ready) await bizCall('files_ping');
  }

  static Future<void> _onAsk(Map<String, dynamic> p) async {
    final d = p['payload'] is Map ? Map<String, dynamic>.from(p['payload'] as Map) : p;
    final id = d['id'], q = d['q'];
    if (id is! String || q is! String) return;
    final text = await searchFolder(q);
    await bizCall('files_answer', {'id': id, 'text': text});
  }
}

class DataPage extends StatefulWidget {
  const DataPage({super.key, required this.companyId});
  final String companyId;
  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  Map<String, dynamic>? _d;
  String _source = 'drive';
  String _scope = 'leads';
  bool _busy = false;
  ({String? name, bool ready}) _folder = (name: null, ready: false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await bizCall('data_get');
    final f = await folderState();
    if (!mounted) return;
    setState(() {
      _d = d;
      _source = d['data_source'] as String? ?? 'drive';
      _scope = d['local_scope'] as String? ?? 'leads';
      _folder = f;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _save() async {
    setState(() => _busy = true);
    final r = await bizCall('data_save', {'data_source': _source, 'local_scope': _scope});
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['error'] != null) return _snack(bizError(r['error'] as String));
    if (_source != 'local') await CompanyHost.stop(forget: true);
    _snack(tr('Сохранено'));
    _load();
  }

  Future<void> _pick() async {
    final name = await pickFolder();
    if (name == null) return;
    await CompanyHost.start(widget.companyId);
    _load();
  }

  Future<void> _grant() async {
    if (await grantFolder()) await CompanyHost.start(widget.companyId);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final c = KColors.of(context);
    final can = d?['can_edit'] == true;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Данные компании'))),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : d['error'] != null
              ? Center(child: Text(bizError(d['error'] as String)))
              : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                  IosSection(header: tr('Где хранятся данные'), children: [
                    RadioListTile<String>(
                      value: 'drive',
                      groupValue: _source,
                      onChanged: can ? (v) => setState(() => _source = v!) : null,
                      title: Text(tr('Google Диск')),
                      subtitle: Text(tr('По умолчанию. Файлы о клиентах и сотрудниках лежат на Диске компании.')),
                      secondary: InfoButton(tr('Google Диск'),
                          tr('Данные остаются на Google Диске вашей компании. Kimaro не копирует их к себе: бот открывает только то, что нужно для ответа. Доступ к Диску можно отключить в любой момент.')),
                    ),
                    RadioListTile<String>(
                      value: 'local',
                      groupValue: _source,
                      onChanged: can ? (v) => setState(() => _source = v!) : null,
                      title: Text(tr('Локально на компьютере')),
                      subtitle: Text(tr('Папка на компьютере компании.')),
                      secondary: InfoButton(tr('Локально на компьютере'),
                          tr('Данные никуда не загружаются: они лежат в папке на вашем компьютере. Когда сотрудник спрашивает Kimaro, например, про клиента, бот ищет в этой папке и берёт только найденные строки. Для этого на компьютере должен быть открыт сайт Kimaro в Chrome или Edge.')),
                    ),
                  ]),
                  if (_source == 'local')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF9500).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Icon(Icons.warning_amber_rounded, color: Color(0xFFFF9500)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(tr('Данные хранятся на вашем компьютере. Если компьютер выключен, никто не сможет получить к ним доступ.')),
                          ),
                        ]),
                      ),
                    ),
                  if (_source == 'local')
                    IosSection(header: tr('Кто может спрашивать бота'), children: [
                      RadioListTile<String>(
                        value: 'leads',
                        groupValue: _scope,
                        onChanged: can ? (v) => setState(() => _scope = v!) : null,
                        title: Text(tr('Только руководители')),
                        subtitle: Text(tr('Главный, генеральный и директора отделов')),
                      ),
                      RadioListTile<String>(
                        value: 'all',
                        groupValue: _scope,
                        onChanged: can ? (v) => setState(() => _scope = v!) : null,
                        title: Text(tr('Все сотрудники')),
                        secondary: InfoButton(tr('Кто может спрашивать бота'),
                            tr('Выбери, кому бот может отвечать по данным из папки. Если там есть зарплаты или личные данные, лучше оставить «Только руководители».')),
                      ),
                    ]),
                  if (can)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: FilledButton(
                        onPressed: _busy ? null : _save,
                        style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnAccent),
                        child: Text(tr('Сохранить')),
                      ),
                    ),
                  if (d['data_source'] == 'local') ..._folderSection(c, d['host_online'] == true),
                  if (d['data_source'] == 'drive')
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(tr('Подключение Google Диска появится вместе с плагином «Google Диск». Пока бот работает с файлами, которые присылают в чат.'),
                          style: TextStyle(color: c.muted)),
                    ),
                ]),
    );
  }

  List<Widget> _folderSection(KColors c, bool online) => [
        IosSection(
          header: tr('Папка на этом компьютере'),
          children: [
            ListTile(
              leading: Icon(online ? Icons.cloud_done : Icons.cloud_off, color: online ? const Color(0xFF34C759) : c.muted),
              title: Text(online ? tr('Компьютер на связи') : tr('Компьютер не на связи')),
              subtitle: Text(tr('Бот видит папку, пока на компьютере открыт сайт Kimaro.')),
              trailing: InfoButton(tr('Папка на этом компьютере'),
                  tr('Открой сайт Kimaro на компьютере, где лежат данные, войди в свой аккаунт и выбери папку. Держи вкладку открытой в рабочее время — тогда бот сможет искать в папке. Файлы: txt, csv, md, json, html, xml. Таблицы Excel сохрани как CSV.')),
            ),
            if (!kIsWeb)
              ListTile(title: Text(tr('Выбрать папку можно только на компьютере: открой сайт Kimaro в Chrome или Edge.')))
            else if (!folderSupported())
              ListTile(title: Text(tr('Этот браузер не умеет открывать папки. Открой сайт Kimaro в Chrome или Edge.')))
            else ...[
              if (_folder.name != null)
                ListTile(
                  leading: const Icon(Icons.folder),
                  title: Text(_folder.name!),
                  subtitle: Text(_folder.ready ? tr('Доступ есть') : tr('Нужно разрешить доступ')),
                  trailing: _folder.ready ? null : TextButton(onPressed: _grant, child: Text(tr('Разрешить доступ'))),
                ),
              ListTile(
                leading: Icon(Icons.create_new_folder, color: kAccent),
                title: Text(_folder.name == null ? tr('Выбрать папку') : tr('Сменить папку')),
                onTap: _pick,
              ),
              if (_folder.name != null)
                ListTile(
                  leading: const Icon(Icons.link_off, color: Color(0xFFFF3B30)),
                  title: Text(tr('Отключить папку на этом компьютере')),
                  onTap: () async {
                    await CompanyHost.stop(forget: true);
                    _load();
                  },
                ),
            ],
          ],
        ),
      ];
}
