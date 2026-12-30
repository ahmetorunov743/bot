import 'glass.dart';
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'icons.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'files.dart';
import 'i18n.dart';
import 'main.dart';
import 'subscription_screen.dart';
import 'theme.dart';

/// Проекты и «Команда»: большую задачу Kimaro делит на части и раздаёт ассистентам,
/// они параллельно ищут в интернете, потом всё сводится в один отчёт.
/// Всё идёт через функцию team — она проверяет владельца и тариф.
Future<Map<String, dynamic>> teamCall(String action, [Map<String, dynamic> args = const {}]) async {
  try {
    final r = await supa.functions.invoke('team', body: {'action': action, ...args}).timeout(const Duration(seconds: 30));
    return r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{};
  } on FunctionException catch (e) {
    final d = e.details is Map ? e.details as Map : const {};
    return {'error': d['error'] ?? 'server', if (d['reply'] != null) 'reply': d['reply']};
  } catch (_) {
    return {'error': 'network'};
  }
}

String teamError(Map<String, dynamic> r) {
  if (r['reply'] is String && (r['reply'] as String).isNotEmpty) return tr('Лимит на сейчас закончился — загляни позже. Больше лимита — в Настройки → Подписка.');
  return switch (r['error']) {
    'name' => tr('Впиши название.'),
    'task' => tr('Опиши задачу подробнее.'),
    'projects_limit' => tr('На твоём тарифе больше проектов не создать. Удали старый или перейди на тариф выше.'),
    'busy' => tr('Команда уже работает над другой задачей. Дождись, пока она закончит.'),
    'day_limit' => tr('На сегодня задач для команды хватит. Завтра продолжим.'),
    'month_limit' || 'window_limit' => tr('Лимит на сейчас закончился — загляни позже. Больше лимита — в Настройки → Подписка.'),
    'not_found' => tr('Не нашёл. Обнови экран.'),
    'network' => tr('Нет связи с сервером. Попробуй ещё раз.'),
    _ => tr('Что-то пошло не так. Попробуй ещё раз.'),
  };
}

// ---------- список проектов ----------

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({super.key});

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  List<Map<String, dynamic>> _items = [];
  int _assistants = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await teamCall('list');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = r['error'] == null ? null : teamError(r);
      _items = [for (final p in (r['projects'] as List? ?? [])) Map<String, dynamic>.from(p as Map)];
      _assistants = (r['assistants'] as num?)?.toInt() ?? 0;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _create() async {
    final got = await editProjectDialog(context);
    if (got == null) return;
    final r = await teamCall('create', got);
    if (r['error'] != null) return _snack(teamError(r));
    await _load();
    final p = r['project'];
    if (p is Map && mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectScreen(project: Map<String, dynamic>.from(p))));
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Проекты'), style: const TextStyle(fontWeight: FontWeight.w600))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        backgroundColor: kAccentDeep,
        foregroundColor: kTextMain,
        shape: const StadiumBorder(),
        icon: const Icon(PhosphorIconsRegular.plus),
        label: Text(tr('Новый проект')),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: ShapeDecoration(color: k.card, shape: smooth(22, side: const BorderSide(color: kGlassBorder))),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('🤝', style: TextStyle(fontSize: 26)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('Команда ассистентов'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        const SizedBox(height: 4),
                        Text(
                          tr('Дай большую задачу — Kimaro разделит её на части и раздаст ассистентам. Они одновременно ищут в интернете, а потом всё сводится в один отчёт с источниками. На твоём тарифе — до {0} ассистентов на задачу.', [_assistants]),
                          style: TextStyle(color: k.muted, height: 1.35),
                        ),
                      ]),
                    ),
                  ]),
                ),
                const SizedBox(height: 16),
                if (_error != null) Text(_error!, style: TextStyle(color: k.muted)),
                if (_items.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(child: Text(tr('Пока нет проектов. Создай первый.'), style: TextStyle(color: k.muted))),
                  ),
                if (_items.isNotEmpty) _Shelf(items: _items, onOpen: (p) async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectScreen(project: p)));
                  _load();
                }),
              ]),
            ),
    );
  }
}

/// Создание или правка проекта: название и инструкция (контекст для команды)
Future<Map<String, dynamic>?> editProjectDialog(BuildContext context, {Map<String, dynamic>? project}) async {
  final name = TextEditingController(text: project?['name'] ?? '');
  final ins = TextEditingController(text: project?['instructions'] ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => GlassDialog(
      title: Text(project == null ? tr('Новый проект') : tr('Проект')),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, maxLength: 80, decoration: InputDecoration(labelText: tr('Название'))),
          TextField(
            controller: ins,
            maxLength: 2000,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: tr('Контекст для команды (необязательно)'),
              hintText: tr('Например: открываю кофейню в Дубае, бюджет 200 000 AED'),
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Сохранить'))),
      ],
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return null;
  return {'name': name.text.trim(), 'instructions': ins.text.trim()};
}

// ---------- проект ----------

class ProjectScreen extends StatefulWidget {
  const ProjectScreen({super.key, required this.project});
  final Map<String, dynamic> project;

  @override
  State<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends State<ProjectScreen> {
  late Map<String, dynamic> _p = Map.of(widget.project);
  final _task = TextEditingController();
  List<Map<String, dynamic>> _runs = [];
  int _assistants = 0;
  bool _starting = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    // Пока кто-то из запусков работает — обновляем список
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_runs.any((r) => !['done', 'failed'].contains(r['status']))) _load();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _task.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await teamCall('runs', {'project_id': _p['id']});
    if (!mounted || r['error'] != null) return;
    setState(() {
      _runs = [for (final x in (r['runs'] as List? ?? [])) Map<String, dynamic>.from(x as Map)];
      _assistants = (r['assistants'] as num?)?.toInt() ?? _assistants;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _start() async {
    final task = _task.text.trim();
    if (task.length < 3) return _snack(tr('Опиши задачу подробнее.'));
    setState(() => _starting = true);
    final r = await teamCall('start', {'project_id': _p['id'], 'task': task, 'lang': appLang.value});
    if (!mounted) return;
    setState(() => _starting = false);
    if (r['error'] != null) {
      _snack(teamError(r));
      if (r['error'] == 'month_limit' || r['error'] == 'window_limit') {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
      }
      return;
    }
    _task.clear();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RunScreen(runId: r['id'] as String)));
    _load();
  }

  Future<void> _edit() async {
    final got = await editProjectDialog(context, project: _p);
    if (got == null) return;
    final r = await teamCall('update', {'id': _p['id'], ...got});
    if (r['error'] != null) return _snack(teamError(r));
    setState(() => _p = {..._p, ...got});
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Удалить проект?')),
        content: Text(tr('Проект и все отчёты команды в нём удалятся навсегда.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'))),
        ],
      ),
    );
    if (ok != true) return;
    final r = await teamCall('delete', {'id': _p['id']});
    if (r['error'] != null) return _snack(teamError(r));
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final ins = (_p['instructions'] as String? ?? '');
    return Scaffold(
      appBar: AppBar(
        title: Text(_p['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(tooltip: tr('Изменить'), icon: const Icon(Icons.edit_outlined), onPressed: _edit),
          IconButton(tooltip: tr('Удалить'), icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (ins.isNotEmpty) ...[
                Text(ins, style: TextStyle(color: k.muted, height: 1.35)),
                const SizedBox(height: 14),
              ],
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(tr('Задача для команды'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _task,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: 4000,
                    decoration: InputDecoration(
                      hintText: tr('Например: найди поставщиков кофейных зёрен в ОАЭ — цены, условия доставки, контакты'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _starting ? null : _start,
                    icon: _starting
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.groups_rounded),
                    label: Text(tr('Запустить команду (до {0} ассистентов)', [_assistants])),
                  ),
                ]),
              ),
              const SizedBox(height: 18),
              if (_runs.isNotEmpty) Text(tr('Задачи'), style: TextStyle(color: k.muted, fontSize: 13)),
              const SizedBox(height: 6),
              for (final r in _runs)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: k.card,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: ListTile(
                    leading: _statusIcon(r['status'] as String?),
                    title: Text(r['task'] ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(_statusText(r), style: TextStyle(color: k.muted, fontSize: 12)),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RunScreen(runId: r['id'] as String)));
                      _load();
                    },
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

Widget _statusIcon(String? s) => switch (s) {
      'done' => const Icon(Icons.task_alt_rounded, color: Colors.green),
      'failed' => const Icon(Icons.error_outline_rounded, color: kDanger),
      _ => const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
    };

String _statusText(Map<String, dynamic> r) {
  final total = (r['n_total'] as num?)?.toInt() ?? 0, done = (r['n_done'] as num?)?.toInt() ?? 0;
  return switch (r['status']) {
    'planning' => tr('Главный ассистент делит задачу на части…'),
    'running' => tr('Ассистенты работают: {0} из {1}', [done, total]),
    'writing' => tr('Собираю общий отчёт…'),
    'done' => tr('Готово · ассистентов: {0}', [total]),
    _ => tr('Не получилось'),
  };
}

// ---------- запуск: живая работа команды и отчёт ----------

class RunScreen extends StatefulWidget {
  const RunScreen({super.key, required this.runId});
  final String runId;

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _run;
  Timer? _poll;
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  bool get _live => _run == null || !['done', 'failed'].contains(_run!['status']);

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_live) _load();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await teamCall('run', {'id': widget.runId});
    if (!mounted || r['run'] is! Map) return;
    setState(() => _run = Map<String, dynamic>.from(r['run'] as Map));
    if (!_live) _poll?.cancel();
  }

  String _failText(String? e) => switch (e) {
        'limit' => tr('Лимит закончился, пока команда работала. Загляни позже — или возьми тариф побольше.'),
        'plan' => tr('Не получилось разделить задачу на части. Попробуй описать её конкретнее.'),
        'timeout' => tr('Команда не успела закончить. Попробуй ещё раз или сузь задачу.'),
        _ => tr('Что-то пошло не так. Попробуй ещё раз.'),
      };

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final run = _run;
    final steps = [for (final s in (run?['plan'] as List? ?? [])) Map<String, dynamic>.from(s as Map)];
    final report = run?['report'] as String?;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Команда'), style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          if (report != null)
            IconButton(
              tooltip: tr('Скопировать отчёт'),
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: report));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Скопировал'))));
              },
            ),
        ],
      ),
      body: run == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Text(run['task'] ?? '', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.35)),
                  const SizedBox(height: 12),
                  Row(children: [
                    _statusIcon(run['status'] as String?),
                    const SizedBox(width: 10),
                    Expanded(child: Text(run['status'] == 'failed' ? _failText(run['error'] as String?) : _statusText(run), style: TextStyle(color: k.muted))),
                  ]),
                  if (steps.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    // Каждый ассистент — кружок: серый ждёт, мигает — работает, зелёный — готово
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, __) => Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final s in steps)
                          Tooltip(
                            message: s['title'] ?? '',
                            child: Container(
                              width: 16,
                              height: 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: switch (s['status']) {
                                  'done' => Colors.green,
                                  'fail' => kDanger.withValues(alpha: 0.7),
                                  'work' => kAccent.withValues(alpha: 0.35 + 0.65 * _pulse.value),
                                  _ => k.muted.withValues(alpha: 0.25),
                                },
                              ),
                            ),
                          ),
                      ]),
                    ),
                  ],
                  if (report != null) ...[
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(18)),
                      child: ReportView(text: report),
                    ),
                    const SizedBox(height: 14),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(tr('Что нашёл каждый ассистент'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      children: [
                        for (final s in steps.where((s) => s['status'] == 'done'))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 4),
                              Text(s['result'] ?? '', style: TextStyle(color: k.muted, height: 1.35)),
                            ]),
                          ),
                      ],
                    ),
                  ],
                ]),
              ),
            ),
    );
  }
}

/// Простой отчёт: «# »/«## » — заголовки, «- » — пункты, ссылки кликабельные.
class ReportView extends StatelessWidget {
  const ReportView({super.key, required this.text});
  final String text;

  Widget _line(BuildContext context, String raw, TextStyle style) {
    final pieces = splitLinks(raw.replaceAll('**', ''));
    return SelectableText.rich(TextSpan(style: style, children: [
      for (final p in pieces)
        p.url == null
            ? TextSpan(text: p.text)
            : TextSpan(
                text: p.text,
                style: TextStyle(color: kAccent, decoration: TextDecoration.underline),
                recognizer: TapGestureRecognizer()..onTap = () => launchUrl(Uri.parse(p.url!), mode: LaunchMode.externalApplication),
              ),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.copyWith(fontSize: 15.5, height: 1.45);
    final out = <Widget>[];
    for (final l in text.split('\n')) {
      final t = l.trimRight();
      if (t.trim().isEmpty) {
        out.add(const SizedBox(height: 8));
      } else if (t.startsWith('#')) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: _line(context, t.replaceFirst(RegExp(r'^#+\s*'), ''), base.copyWith(fontWeight: FontWeight.w700, fontSize: t.startsWith('##') ? 17 : 19)),
        ));
      } else if (RegExp(r'^\s*[-*•]\s+').hasMatch(t)) {
        out.add(Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('•  ', style: base.copyWith(color: kAccent)),
            Expanded(child: _line(context, t.replaceFirst(RegExp(r'^\s*[-*•]\s+'), ''), base)),
          ]),
        ));
      } else {
        out.add(Padding(padding: const EdgeInsets.only(bottom: 3), child: _line(context, t, base)));
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }
}


/// Проекты как книги на полке: корешок-цвет слева, название, под каждым рядом — полка.
class _Shelf extends StatelessWidget {
  const _Shelf({required this.items, required this.onOpen});
  final List<Map<String, dynamic>> items;
  final ValueChanged<Map<String, dynamic>> onOpen;

  // Корешки — тёплые оттенки одной гаммы, без кислотных цветов
  static const _spines = [
    [Color(0xFFE8A86B), Color(0xFFB87442)],
    [Color(0xFF8C5A33), Color(0xFF5E3B21)],
    [Color(0xFFC9A27E), Color(0xFF8E6B4B)],
    [Color(0xFF9A7B66), Color(0xFF5F4A3D)],
    [Color(0xFFD08A5B), Color(0xFF94562E)],
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 900 ? 5 : c.maxWidth > 640 ? 4 : c.maxWidth > 400 ? 3 : 2;
      const gap = 12.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      final rows = <Widget>[];
      for (var i = 0; i < items.length; i += cols) {
        final row = items.sublist(i, (i + cols).clamp(0, items.length));
        rows.add(Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var j = 0; j < row.length; j++) ...[
              if (j > 0) const SizedBox(width: gap),
              SizedBox(width: w, child: _Book(project: row[j], spine: _spines[(i + j) % _spines.length], onTap: () => onOpen(row[j]))),
            ],
          ]),
          // Полка
          Container(
            height: 7,
            margin: const EdgeInsets.only(top: 2, bottom: 22),
            decoration: ShapeDecoration(
              shape: smooth(4),
              gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x388C5A33), Color(0x148C5A33)]),
              shadows: const [BoxShadow(color: Color(0x40000000), blurRadius: 10, offset: Offset(0, 6))],
            ),
          ),
        ]));
      }
      return Column(children: rows);
    });
  }
}

class _Book extends StatelessWidget {
  const _Book({required this.project, required this.spine, required this.onTap});
  final Map<String, dynamic> project;
  final List<Color> spine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final name = (project['name'] as String?) ?? '';
    final about = (project['instructions'] as String?) ?? '';
    return GestureDetector(
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: 0.92,
        child: Container(
          decoration: ShapeDecoration(
            color: k.card,
            shape: smooth(18, side: const BorderSide(color: kGlassBorder)),
          ),
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // Корешок
              Container(
                width: 14,
                decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: spine)),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(PhosphorIconsRegular.bookOpen, size: 20, color: spine.first),
                    const SizedBox(height: 10),
                    Text(name, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.25)),
                    const SizedBox(height: 6),
                    if (about.isNotEmpty)
                      Expanded(
                        child: Text(about, maxLines: 4, overflow: TextOverflow.fade, style: TextStyle(color: k.muted, fontSize: 12.5, height: 1.3)),
                      )
                    else
                      const Spacer(),
                    Align(alignment: Alignment.bottomRight, child: Icon(PhosphorIconsRegular.caretRight, size: 16, color: k.muted)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
