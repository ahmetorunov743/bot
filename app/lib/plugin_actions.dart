// Этап 6: действия плагинов, которые что-то меняют у пользователя (GitHub, почта).
// Бот только предлагает — выполняется после «Да». Каждое решение пишется в журнал.
import 'package:flutter/material.dart';

import 'i18n.dart';
import 'main.dart';
import 'theme.dart';

/// Подтвердить или отклонить действие на сервере. Возвращает (статус, результат).
Future<(String, String?)> decideAction(String id, {required bool yes, String plugin = 'github'}) async {
  // Spotify подтверждается через функцию connect
  final fn = plugin == 'spotify' ? 'connect' : plugin;
  final r = await supa.functions.invoke(fn, body: {'action': 'confirm', 'id': id, 'yes': yes});
  final d = (r.data as Map?) ?? const {};
  return ((d['status'] ?? 'failed').toString(), d['result']?.toString());
}

IconData pluginIcon(Object? p) => switch (p) {
      'email' => Icons.mail_rounded,
      'drive' => Icons.add_to_drive,
      'spotify' => Icons.music_note_rounded,
      _ => Icons.code_rounded,
    };
String pluginLabel(Object? p) => switch (p) {
      'email' => tr('Почта'),
      'drive' => tr('Google Диск'),
      'spotify' => 'Spotify',
      _ => 'GitHub',
    };

/// Ждёт ли подтверждения действие из последнего ответа бота (для набранного «да»)
Future<Map<String, dynamic>?> loadAction(String id) async {
  final row = await supa.from('plugin_actions').select('id,plugin,kind,summary,status,result,created_at,decided_at').eq('id', id).maybeSingle();
  return row;
}

final _yesRe = RegExp(r'^\s*(да|ага|ок|окей|давай|подтверждаю|выполняй|yes|yep|ok|okay|confirm|نعم|हाँ|हां)[\s!.]*$', caseSensitive: false);
final _noRe = RegExp(r'^\s*(нет|не надо|отмена|no|nope|cancel|لا|नहीं)[\s!.]*$', caseSensitive: false);
bool? yesNo(String s) => _yesRe.hasMatch(s) ? true : (_noRe.hasMatch(s) ? false : null);

String statusText(String s) => switch (s) {
      'pending' => tr('Ждёт твоего «да»'),
      'done' => tr('Выполнено'),
      'failed' => tr('Не получилось'),
      'rejected' => tr('Отклонено'),
      'expired' => tr('Истекло'),
      _ => s,
    };

Color statusColor(String s) => switch (s) {
      'done' => const Color(0xFF34C759),
      'failed' => const Color(0xFFFF3B30),
      'pending' => kAccent,
      _ => Colors.grey,
    };

/// Шина: чат сообщает карточке, что пользователь набрал «да»/«нет»
final confirmBus = ValueNotifier<(String, bool)?>(null);

class ConfirmCard extends StatefulWidget {
  const ConfirmCard({super.key, required this.id});
  final String id;

  @override
  State<ConfirmCard> createState() => _ConfirmCardState();
}

class _ConfirmCardState extends State<ConfirmCard> {
  Map<String, dynamic>? _row;
  bool _busy = false;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load();
    confirmBus.addListener(_onBus);
  }

  @override
  void dispose() {
    confirmBus.removeListener(_onBus);
    super.dispose();
  }

  void _onBus() {
    final v = confirmBus.value;
    if (v != null && v.$1 == widget.id) _decide(v.$2);
  }

  Future<void> _load() async {
    try {
      final r = await loadAction(widget.id);
      if (!mounted) return;
      setState(() {
        _row = r;
        _missing = r == null;
      });
    } catch (_) {
      if (mounted) setState(() => _missing = true);
    }
  }

  Future<void> _decide(bool yes) async {
    final row = _row;
    if (_busy || row == null || row['status'] != 'pending') return;
    setState(() => _busy = true);
    try {
      final (st, res) = await decideAction(widget.id, yes: yes, plugin: (row['plugin'] ?? 'github').toString());
      if (!mounted) return;
      setState(() => _row = {...row, 'status': st, 'result': res});
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Не получилось, попробуй ещё раз'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final row = _row;
    if (_missing) {
      return Padding(padding: const EdgeInsets.all(8), child: Text(tr('Действие больше недоступно'), style: TextStyle(color: k.muted)));
    }
    if (row == null) {
      return const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final st = (row['status'] ?? '').toString();
    final result = row['result']?.toString();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(14),
      constraints: const BoxConstraints(maxWidth: 520),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: statusColor(st).withValues(alpha: 0.5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(pluginIcon(row['plugin']), size: 18, color: statusColor(st)),
          const SizedBox(width: 6),
          Expanded(child: Text(tr('Kimaro хочет выполнить действие'), style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 8),
        SelectableText((row['summary'] ?? '').toString(), style: const TextStyle(fontSize: 14, height: 1.4)),
        const SizedBox(height: 10),
        if (st == 'pending')
          _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: () => _decide(true), icon: const Icon(Icons.check_rounded, size: 18), label: Text(tr('Да, выполнить'))),
                  OutlinedButton(onPressed: () => _decide(false), child: Text(tr('Нет'))),
                ])
        else ...[
          Text(statusText(st), style: TextStyle(color: statusColor(st), fontWeight: FontWeight.w600)),
          if (result != null && result.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(result, style: TextStyle(color: k.muted, fontSize: 13)),
          ],
        ],
      ]),
    );
  }
}

/// Настройки → «Журнал действий»: всё, что пользователь разрешал или отклонял
class ActionsJournalScreen extends StatefulWidget {
  const ActionsJournalScreen({super.key});

  @override
  State<ActionsJournalScreen> createState() => _ActionsJournalScreenState();
}

class _ActionsJournalScreenState extends State<ActionsJournalScreen> {
  List<Map<String, dynamic>>? _rows;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supa
          .from('plugin_actions')
          .select('id,plugin,kind,summary,status,result,created_at,decided_at')
          .order('created_at', ascending: false)
          .limit(200);
      if (mounted) setState(() => _rows = List<Map<String, dynamic>>.from(r));
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  String _when(String? iso) {
    if (iso == null) return '';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Журнал действий'))),
      body: _error
          ? Center(child: Text(tr('Не удалось загрузить')))
          : rows == null
              ? const Center(child: CircularProgressIndicator())
              : rows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(tr('Здесь будет всё, что ты разрешил Kimaro сделать в GitHub, почте, на Google Диске и в Spotify — с датой и временем.'),
                            textAlign: TextAlign.center, style: TextStyle(color: k.muted)),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final r = rows[i];
                          final st = (r['status'] ?? '').toString();
                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(14)),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Text(pluginLabel(r['plugin']), style: const TextStyle(fontWeight: FontWeight.w700)),
                                const Spacer(),
                                Text(statusText(st), style: TextStyle(color: statusColor(st), fontSize: 12, fontWeight: FontWeight.w600)),
                              ]),
                              const SizedBox(height: 6),
                              Text((r['summary'] ?? '').toString(), style: const TextStyle(height: 1.35)),
                              if ((r['result'] ?? '').toString().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(r['result'].toString(), style: TextStyle(color: k.muted, fontSize: 13)),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                '${tr('Предложено')}: ${_when(r['created_at']?.toString())}'
                                '${r['decided_at'] != null ? '  ·  ${tr('Решение')}: ${_when(r['decided_at'].toString())}' : ''}',
                                style: TextStyle(color: k.muted, fontSize: 12),
                              ),
                            ]),
                          );
                        },
                      ),
                    ),
    );
  }
}
