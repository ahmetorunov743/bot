import 'glass.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:highlight/highlight.dart' show highlight, Node;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'billing.dart';
import 'files.dart';
import 'i18n.dart';
import 'info_button.dart';
import 'main.dart' show supa;
import 'plugin_actions.dart';
import 'subscription_screen.dart';
import 'theme.dart';

// Этап 5: Kimaro Код — проект с файлами, редактор с подсветкой и ИИ-напарник.
// Файлы хранятся на устройстве (в браузере — в его хранилище). С каждым сообщением
// на сервер уходит снимок проекта, ИИ отвечает изменениями в блоках ```file:путь.

const _codePlans = {'pro', 'business_director', 'business_member'};
const _maxProjectBytes = 2 * 1024 * 1024;
const _maxFileBytes = 300 * 1024;
const _storeKey = 'kimaro_code_v1';

class CodeProject {
  CodeProject({required this.id, required this.name, Map<String, String>? files, this.convId, List<Map<String, String>>? chat, this.ghRepo, this.ghRef, Map<String, String>? ghBase})
      : files = files ?? {},
        chat = chat ?? [],
        ghBase = ghBase ?? {};
  final String id;
  String name;
  final Map<String, String> files;
  String? convId;
  final List<Map<String, String>> chat; // {role, content}
  // Откуда проект открыт в GitHub: репозиторий, ветка и отпечатки файлов на момент открытия
  String? ghRepo;
  String? ghRef;
  final Map<String, String> ghBase;

  int get bytes => files.entries.fold(0, (s, e) => s + e.key.length + e.value.length);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'files': files, 'conv': convId, 'chat': chat, 'gh_repo': ghRepo, 'gh_ref': ghRef, 'gh_base': ghBase};
  static CodeProject fromJson(Map m) => CodeProject(
        id: m['id'] as String,
        name: m['name'] as String? ?? 'project',
        files: Map<String, String>.from((m['files'] as Map?) ?? const {}),
        convId: m['conv'] as String?,
        chat: [for (final c in (m['chat'] as List?) ?? const []) Map<String, String>.from(c as Map)],
        ghRepo: m['gh_repo'] as String?,
        ghRef: m['gh_ref'] as String?,
        ghBase: Map<String, String>.from((m['gh_base'] as Map?) ?? const {}),
      );
}

/// Отпечаток содержимого файла (FNV-1a), одинаковый на сайте и в приложении
String fileHash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return '${h.toRadixString(16)}:${s.length}';
}

class _Store {
  static Future<List<CodeProject>> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_storeKey);
      if (raw == null) return [];
      return [for (final p in jsonDecode(raw) as List) CodeProject.fromJson(p as Map)];
    } catch (_) {
      return [];
    }
  }

  static Future<bool> save(List<CodeProject> ps) async {
    try {
      return await (await SharedPreferences.getInstance()).setString(_storeKey, jsonEncode([for (final p in ps) p.toJson()]));
    } catch (_) {
      return false;
    }
  }
}

// ---------- подсветка синтаксиса ----------
const _hl = <String, Color>{
  'keyword': Color(0xFFC678DD),
  'built_in': Color(0xFFE6C07B),
  'type': Color(0xFFE6C07B),
  'literal': Color(0xFF56B6C2),
  'number': Color(0xFFD19A66),
  'string': Color(0xFF98C379),
  'comment': Color(0xFF7F848E),
  'meta': Color(0xFF61AFEF),
  'title': Color(0xFF61AFEF),
  'function': Color(0xFF61AFEF),
  'attr': Color(0xFFD19A66),
  'attribute': Color(0xFFD19A66),
  'tag': Color(0xFFE06C75),
  'name': Color(0xFFE06C75),
  'selector-tag': Color(0xFFE06C75),
  'selector-class': Color(0xFFD19A66),
  'variable': Color(0xFFE06C75),
  'params': Color(0xFFABB2BF),
  'symbol': Color(0xFF56B6C2),
  'regexp': Color(0xFF98C379),
  'subst': Color(0xFFE06C75),
};

String? langOf(String path) {
  final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'dart' => 'dart',
    'js' || 'mjs' || 'cjs' || 'jsx' => 'javascript',
    'ts' || 'tsx' => 'typescript',
    'py' => 'python',
    'html' || 'htm' || 'xml' || 'svg' => 'xml',
    'css' => 'css',
    'scss' => 'scss',
    'json' => 'json',
    'yaml' || 'yml' => 'yaml',
    'md' => 'markdown',
    'sh' || 'bash' => 'bash',
    'java' => 'java',
    'kt' || 'kts' => 'kotlin',
    'swift' => 'swift',
    'go' => 'go',
    'rs' => 'rust',
    'c' || 'h' => 'cpp',
    'cpp' || 'cc' || 'hpp' => 'cpp',
    'cs' => 'cs',
    'php' => 'php',
    'rb' => 'ruby',
    'sql' => 'sql',
    'gradle' => 'gradle',
    _ => null,
  };
}

class _HighlightController extends TextEditingController {
  String? lang;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    if (lang == null || text.length > 80000) return TextSpan(style: base, text: text);
    try {
      final nodes = highlight.parse(text, language: lang).nodes ?? const <Node>[];
      return TextSpan(style: base, children: _spans(nodes, null));
    } catch (_) {
      return TextSpan(style: base, text: text);
    }
  }

  List<TextSpan> _spans(List<Node> nodes, Color? inherited) {
    final out = <TextSpan>[];
    for (final n in nodes) {
      final c = _hl[n.className] ?? inherited;
      if (n.value != null) {
        out.add(TextSpan(text: n.value, style: c == null ? null : TextStyle(color: c)));
      } else if (n.children != null) {
        out.add(TextSpan(children: _spans(n.children!, c)));
      }
    }
    return out;
  }
}

// ---------- разбор ответа ИИ ----------
final _fileRe = RegExp(r'```file:([^\n`]+)\n([\s\S]*?)\n?```');
final _delRe = RegExp(r'```delete:([^\n`]+)```');

class _Change {
  _Change(this.path, this.content); // content == null — удаление
  final String path;
  final String? content;
}

List<_Change> parseChanges(String reply) => [
      for (final m in _fileRe.allMatches(reply)) _Change(m.group(1)!.trim(), m.group(2)!),
      for (final m in _delRe.allMatches(reply)) _Change(m.group(1)!.trim(), null),
    ];

String stripChanges(String reply) => reply
    .replaceAllMapped(_fileRe, (m) => '\n✎ ${m.group(1)!.trim()}\n')
    .replaceAllMapped(_delRe, (m) => '\n🗑 ${m.group(1)!.trim()}\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

String? cleanPath(String raw) {
  final p = raw.trim().replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
  if (p.isEmpty || p.length > 200 || p.contains('..') || !RegExp(r'^[\w\-./ @+()]+$').hasMatch(p)) return null;
  return p;
}

bool _isText(Uint8List b) => !b.take(4096).contains(0);

// ---------- экран ----------
class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key});
  @override
  State<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<CodeScreen> {
  bool? _allowed;
  bool _ghBusy = false;
  List<CodeProject> _projects = [];
  CodeProject? _p;
  String? _open;
  final _editor = _HighlightController();
  final _input = TextEditingController();
  final _chatScroll = ScrollController();
  bool _sending = false;
  Map<String, String?>? _undo; // снимок до последних изменений ИИ
  Timer? _saveT;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _init();
    _editor.addListener(_onEdit);
  }

  @override
  void dispose() {
    _saveT?.cancel();
    _save();
    _editor.dispose();
    _input.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final b = await Billing.loadState();
    final ps = await _Store.load();
    if (!mounted) return;
    setState(() {
      _allowed = _codePlans.contains(b.effective);
      _projects = ps;
      if (ps.isNotEmpty) _select(ps.first);
    });
  }

  void _select(CodeProject p) {
    _p = p;
    _undo = null;
    final paths = p.files.keys.toList()..sort();
    _openFile(paths.isEmpty ? null : paths.first);
  }

  void _openFile(String? path) {
    _open = path;
    _editor.lang = path == null ? null : langOf(path);
    _editor.value = TextEditingValue(text: path == null ? '' : _p?.files[path] ?? '');
  }

  void _onEdit() {
    final p = _p, o = _open;
    if (p == null || o == null || p.files[o] == _editor.text) return;
    p.files[o] = _editor.text;
    _saveT?.cancel();
    _saveT = Timer(const Duration(milliseconds: 800), _save);
  }

  Future<void> _save() async {
    if (!await _Store.save(_projects) && mounted) _snack(tr('Не смог сохранить проект: хранилище устройства переполнено.'));
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  String _newId() => '${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(1 << 20)}';

  Future<String?> _ask(String title, {String initial = '', String hint = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint), onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Готово'))),
        ],
      ),
    );
  }

  Future<void> _newProject() async {
    final name = (await _ask(tr('Новый проект'), hint: 'my-app'))?.trim();
    if (name == null || name.isEmpty) return;
    final p = CodeProject(id: _newId(), name: name.length > 60 ? name.substring(0, 60) : name);
    setState(() {
      _projects.insert(0, p);
      _select(p);
    });
    _save();
  }

  Future<CodeProject> _target(String fallbackName) async {
    if (_p != null) return _p!;
    final p = CodeProject(id: _newId(), name: fallbackName);
    _projects.insert(0, p);
    return p;
  }

  /// Добавить файлы в проект с проверкой размера
  int _addFiles(CodeProject p, Map<String, Uint8List> raw) {
    var added = 0, skipped = 0;
    for (final e in raw.entries) {
      final path = cleanPath(e.key);
      if (path == null || e.value.length > _maxFileBytes || !_isText(e.value)) {
        skipped++;
        continue;
      }
      final text = utf8.decode(e.value, allowMalformed: true);
      if (p.bytes + text.length > _maxProjectBytes) {
        skipped++;
        continue;
      }
      p.files[path] = text;
      added++;
    }
    if (skipped > 0) _snack(tr('Пропущено файлов: {0} (картинки, слишком большие или проект переполнен).', ['$skipped']));
    return added;
  }

  Future<void> _importFiles() async {
    final r = await FilePicker.pickFiles(allowMultiple: true, withData: true);
    if (r == null) return;
    final p = await _target('project');
    final n = _addFiles(p, {for (final f in r.files) if (f.bytes != null) f.name: f.bytes!});
    setState(() => _select(p));
    _save();
    if (n > 0) _snack(tr('Добавлено файлов: {0}', ['$n']));
  }

  Future<void> _importZip() async {
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip'], withData: true);
    final bytes = r?.files.firstOrNull?.bytes;
    if (bytes == null) return;
    try {
      final arc = ZipDecoder().decodeBytes(bytes);
      final files = {
        for (final f in arc.files)
          if (f.isFile && !f.name.split('/').any((s) => s.startsWith('.') || s == 'node_modules' || s == 'build'))
            f.name: f.content,
      };
      // общий верхний каталог (my-app/...) убираем
      final tops = files.keys.map((k) => k.split('/').first).toSet();
      final strip = tops.length == 1 && files.keys.every((k) => k.contains('/'));
      final name = (r!.files.first.name).replaceAll(RegExp(r'\.zip$', caseSensitive: false), '');
      final p = CodeProject(id: _newId(), name: name);
      final n = _addFiles(p, {for (final e in files.entries) strip ? e.key.substring(e.key.indexOf('/') + 1) : e.key: e.value});
      setState(() {
        _projects.insert(0, p);
        _select(p);
      });
      _save();
      _snack(tr('Добавлено файлов: {0}', ['$n']));
    } catch (_) {
      _snack(tr('Не смог открыть архив.'));
    }
  }

  Future<void> _exportZip() async {
    final p = _p;
    if (p == null || p.files.isEmpty) return;
    final arc = Archive();
    for (final e in p.files.entries) {
      final b = utf8.encode(e.value);
      arc.addFile(ArchiveFile(e.key, b.length, b));
    }
    final out = ZipEncoder().encode(arc);
    await saveBytes(p.name.replaceAll(RegExp(r'[^\w\-]+'), '_'), 'zip', Uint8List.fromList(out), mime: MimeType.zip);
  }

  Future<void> _newFile() async {
    final p = await _target('project');
    final raw = await _ask(tr('Новый файл'), hint: 'lib/main.dart');
    final path = raw == null ? null : cleanPath(raw);
    if (path == null) return;
    setState(() {
      p.files.putIfAbsent(path, () => '');
      _select(p);
      _openFile(path);
      _tab = 1;
    });
    _save();
  }

  Future<void> _fileMenu(String path, String action) async {
    final p = _p!;
    if (action == 'delete') {
      setState(() {
        p.files.remove(path);
        if (_open == path) _openFile(null);
      });
    } else {
      final np = cleanPath(await _ask(tr('Переименовать'), initial: path) ?? '');
      if (np == null || np == path) return;
      setState(() {
        p.files[np] = p.files.remove(path) ?? '';
        if (_open == path) _openFile(np);
      });
    }
    _save();
  }

  String _ghErr(Object e) {
    if (e is FunctionException) {
      final d = e.details;
      if (d is Map && d['reply'] is String) return d['reply'] as String;
    }
    return tr('GitHub не ответил, попробуй ещё раз');
  }

  Future<Map<String, dynamic>> _gh(Map<String, dynamic> body) async {
    final r = await supa.functions.invoke('github', body: body);
    return Map<String, dynamic>.from(r.data as Map);
  }

  Future<String?> _pickRepo({bool pushOnly = false}) async {
    List repos;
    try {
      repos = (await _gh({'action': 'repos'}))['repos'] as List? ?? const [];
    } catch (e) {
      _snack(_ghErr(e));
      return null;
    }
    if (pushOnly) repos = repos.where((r) => (r as Map)['push'] == true).toList();
    if (!mounted) return null;
    if (repos.isEmpty) {
      _snack(tr('Нет доступных репозиториев'));
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Репозиторий')),
        children: [
          SizedBox(
            width: 420,
            height: math.min(420, 56.0 * repos.length),
            child: ListView(children: [
              for (final r in repos.cast<Map>())
                ListTile(
                  leading: Icon(r['private'] == true ? Icons.lock_outline : Icons.public, size: 18),
                  title: Text(r['name'].toString(), overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(ctx, r['name'].toString()),
                ),
            ]),
          ),
        ],
      ),
    );
  }

  Future<void> _ghOpen() async {
    final repo = await _pickRepo();
    if (repo == null) return;
    setState(() => _ghBusy = true);
    try {
      final d = await _gh({'action': 'import', 'repo': repo});
      final files = Map<String, String>.from(d['files'] as Map? ?? const {});
      final p = CodeProject(id: _newId(), name: repo.split('/').last, ghRepo: repo, ghRef: d['ref'] as String?);
      final n = _addFiles(p, {for (final e in files.entries) e.key: Uint8List.fromList(utf8.encode(e.value))});
      for (final e in p.files.entries) {
        p.ghBase[e.key] = fileHash(e.value);
      }
      setState(() {
        _projects.insert(0, p);
        _select(p);
      });
      _save();
      _snack(tr('Добавлено файлов: {0}', ['$n']));
    } catch (e) {
      _snack(_ghErr(e));
    } finally {
      if (mounted) setState(() => _ghBusy = false);
    }
  }

  Future<void> _ghPush() async {
    final p = _p;
    if (p == null) return;
    final repo = p.ghRepo ?? await _pickRepo(pushOnly: true);
    if (repo == null) return;
    // Только то, что поменялось с момента открытия
    final changed = [
      for (final e in p.files.entries)
        if (p.ghBase[e.key] != fileHash(e.value)) {'path': e.key, 'content': e.value},
    ];
    final deleted = [for (final k in p.ghBase.keys) if (!p.files.containsKey(k)) k];
    if (changed.isEmpty && deleted.isEmpty) {
      _snack(tr('Нет изменений для отправки'));
      return;
    }
    final title = (await _ask(tr('Название pull request'), hint: tr('Что изменилось')))?.trim();
    if (title == null || title.isEmpty) return;
    setState(() => _ghBusy = true);
    Map<String, dynamic> st;
    try {
      st = await _gh({'action': 'propose', 'repo': repo, 'base': p.ghRef, 'title': title, 'files': changed, 'delete': deleted});
    } catch (e) {
      _snack(_ghErr(e));
      if (mounted) setState(() => _ghBusy = false);
      return;
    } finally {
      if (mounted) setState(() => _ghBusy = false);
    }
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Kimaro хочет выполнить действие')),
        content: SingleChildScrollView(child: SelectableText(st['summary'].toString())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Нет'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Да, выполнить'))),
        ],
      ),
    );
    setState(() => _ghBusy = true);
    try {
      final (status, result) = await decideAction(st['id'].toString(), yes: yes == true);
      if (status == 'done' && p.ghRepo == null) {
        p.ghRepo = repo;
        _save();
      }
      _snack(status == 'done' ? (result ?? tr('Выполнено')) : statusText(status) + (result != null ? ': $result' : ''));
    } catch (e) {
      _snack(_ghErr(e));
    } finally {
      if (mounted) setState(() => _ghBusy = false);
    }
  }

  Future<void> _projectMenu(String a) async {
    final p = _p;
    switch (a) {
      case 'new':
        return _newProject();
      case 'files':
        return _importFiles();
      case 'zip':
        return _importZip();
      case 'export':
        return _exportZip();
      case 'gh_open':
        return _ghOpen();
      case 'gh_push':
        return _ghPush();
      case 'rename':
        final n = (await _ask(tr('Переименовать'), initial: p?.name ?? ''))?.trim();
        if (p == null || n == null || n.isEmpty) return;
        setState(() => p.name = n);
        return _save();
      case 'delete':
        if (p == null) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => GlassDialog(
            title: Text(tr('Удалить проект «{0}»?', [p.name])),
            content: Text(tr('Файлы удалятся с этого устройства. Скачай ZIP, если они ещё нужны.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'), style: const TextStyle(color: kDanger))),
            ],
          ),
        );
        if (ok != true) return;
        setState(() {
          _projects.remove(p);
          _p = null;
          _openFile(null);
          if (_projects.isNotEmpty) _select(_projects.first);
        });
        return _save();
    }
  }

  // ---------- чат ----------
  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final p = await _target('project');
    setState(() {
      _sending = true;
      p.chat.add({'role': 'user', 'content': text});
      _input.clear();
    });
    _scrollDown();
    try {
      final res = await supa.functions.invoke('chat', body: {
        'message': text,
        'conversation_id': p.convId,
        'mode': 'code',
        'lang': appLang.value,
        'workspace': {
          'name': p.name,
          'active': _open,
          'files': _snapshot(p),
        },
      }).timeout(const Duration(seconds: 240));
      final data = res.data as Map<String, dynamic>;
      p.convId = data['conversation_id'] as String? ?? p.convId;
      final reply = data['reply'] as String? ?? '';
      _apply(p, parseChanges(reply));
      setState(() => p.chat.add({'role': 'assistant', 'content': reply}));
    } on FunctionException catch (e) {
      final d = e.details;
      if (d is Map && d['error'] == 'code_locked') setState(() => _allowed = false);
      setState(() => p.chat.add({'role': 'assistant', 'content': serverError(d, tr('Что-то сломалось. Попробуй ещё раз.'))}));
    } catch (_) {
      setState(() => p.chat.add({'role': 'assistant', 'content': tr('Нет связи. Попробуй ещё раз.')}));
    } finally {
      if (p.chat.length > 80) p.chat.removeRange(0, p.chat.length - 80);
      if (mounted) setState(() => _sending = false);
      _save();
      _scrollDown();
    }
  }

  /// Снимок проекта для сервера: открытый файл первым, всего до ~150 тыс. символов, остальное — только пути
  List<Map<String, String?>> _snapshot(CodeProject p) {
    final paths = p.files.keys.toList()..sort((a, b) => a == _open ? -1 : b == _open ? 1 : a.compareTo(b));
    var budget = 150000;
    final out = <Map<String, String?>>[];
    for (final path in paths.take(300)) {
      final text = p.files[path]!;
      final fits = text.length <= budget;
      if (fits) budget -= text.length;
      out.add({'path': path, 'content': fits ? text : null});
    }
    return out;
  }

  void _apply(CodeProject p, List<_Change> changes) {
    if (changes.isEmpty) return;
    final undo = <String, String?>{};
    for (final c in changes) {
      final path = cleanPath(c.path);
      if (path == null) continue;
      undo.putIfAbsent(path, () => p.files[path]);
      if (c.content == null) {
        p.files.remove(path);
      } else {
        p.files[path] = c.content!;
      }
    }
    _undo = undo;
    final first = changes.map((c) => cleanPath(c.path)).firstWhere((x) => x != null && p.files.containsKey(x), orElse: () => null);
    _openFile(first ?? (p.files.containsKey(_open) ? _open : null));
  }

  void _undoLast() {
    final p = _p, u = _undo;
    if (p == null || u == null) return;
    setState(() {
      u.forEach((k, v) => v == null ? p.files.remove(k) : p.files[k] = v);
      _undo = null;
      _openFile(p.files.containsKey(_open) ? _open : null);
    });
    _save();
    _snack(tr('Изменения отменены'));
  }

  void _scrollDown() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_chatScroll.hasClients) _chatScroll.animateTo(_chatScroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  // ---------- вид ----------
  @override
  Widget build(BuildContext context) {
    if (_allowed == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_allowed == false) return _locked();
    final wide = MediaQuery.of(context).size.width >= 1000;
    return Scaffold(
      appBar: AppBar(
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: Text(_p?.name ?? 'Kimaro Код', overflow: TextOverflow.ellipsis)),
          if (_projects.length > 1)
            GlassMenuButton<CodeProject>(
              icon: const Icon(Icons.expand_more),
              tooltip: tr('Проекты'),
              onSelected: (p) => setState(() => _select(p)),
              items: () => [for (final p in _projects) GlassMenuItem(p, p.name)],
            ),
        ]),
        actions: [
          if (_ghBusy) const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          InfoButton('Kimaro Код',
              tr('Kimaro Код — напарник-программист. Открой свои файлы или ZIP проекта, опиши задачу в чате — Kimaro прочитает проект, напишет или исправит код и сразу внесёт изменения в файлы. Любое изменение можно отменить. Файлы хранятся на этом устройстве, готовый проект скачивается ZIP-архивом.')),
          GlassMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: _projectMenu,
            items: () => [
              GlassMenuItem('new', tr('Новый проект'), icon: Icons.add),
              GlassMenuItem('files', tr('Открыть файлы'), icon: Icons.folder_open_outlined),
              GlassMenuItem('zip', tr('Открыть ZIP'), icon: Icons.archive_outlined),
              GlassMenuItem('gh_open', tr('Открыть из GitHub'), icon: Icons.download_outlined),
              if (_p != null) ...[
                GlassMenuItem('gh_push', tr('Отправить в GitHub'), icon: Icons.upload_outlined),
                GlassMenuItem('export', tr('Скачать ZIP'), icon: Icons.file_download_outlined),
                GlassMenuItem('rename', tr('Переименовать'), icon: Icons.edit_outlined),
                GlassMenuItem('delete', tr('Удалить проект'), icon: Icons.delete_outline, danger: true),
              ],
            ],
          ),
        ],
      ),
      body: _p == null && _projects.isEmpty
          ? _empty()
          : wide
              ? Row(children: [
                  SizedBox(width: 250, child: _tree()),
                  const VerticalDivider(width: 1),
                  Expanded(child: _editorView()),
                  const VerticalDivider(width: 1),
                  SizedBox(width: 400, child: _chat()),
                ])
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: 0, label: Text(tr('Файлы')), icon: const Icon(Icons.folder_outlined)),
                        ButtonSegment(value: 1, label: Text(tr('Код')), icon: const Icon(Icons.code)),
                        ButtonSegment(value: 2, label: Text(tr('Чат')), icon: const Icon(Icons.forum_outlined)),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (s) => setState(() => _tab = s.first),
                    ),
                  ),
                  Expanded(child: IndexedStack(index: _tab, children: [_tree(), _editorView(), _chat()])),
                ]),
    );
  }

  Widget _locked() {
    final c = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Kimaro Код')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline, size: 56, color: kAccent),
            const SizedBox(height: 16),
            Text(tr('Kimaro Код доступен в Pro'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(tr('Напарник-программист: читает твой проект, пишет и исправляет код прямо в файлах. Есть в Pro и Бизнесе.'),
                textAlign: TextAlign.center, style: TextStyle(color: c.muted)),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnAccent),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
              child: Text(tr('Посмотреть Pro')),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _empty() {
    final c = KColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.terminal, size: 56, color: kAccent),
          const SizedBox(height: 12),
          const Text('Kimaro Код', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(tr('Начни новый проект или открой свои файлы.'), style: TextStyle(color: c.muted), textAlign: TextAlign.center),
          const SizedBox(height: 20),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnAccent),
              onPressed: _newProject,
              icon: const Icon(Icons.add),
              label: Text(tr('Новый проект')),
            ),
            OutlinedButton.icon(onPressed: _importFiles, icon: const Icon(Icons.upload_file), label: Text(tr('Открыть файлы'))),
            OutlinedButton.icon(onPressed: _importZip, icon: const Icon(Icons.folder_zip_outlined), label: Text(tr('Открыть ZIP'))),
          ]),
        ]),
      ),
    );
  }

  Widget _tree() {
    final p = _p;
    final c = KColors.of(context);
    final paths = (p?.files.keys.toList() ?? <String>[])..sort();
    return Column(children: [
      ListTile(
        dense: true,
        title: Text(tr('Файлы ({0})', ['${paths.length}']), style: TextStyle(color: c.muted)),
        trailing: IconButton(icon: const Icon(Icons.note_add_outlined), tooltip: tr('Новый файл'), onPressed: _newFile),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: paths.length,
          itemBuilder: (_, i) {
            final path = paths[i];
            final slash = path.lastIndexOf('/');
            return ListTile(
              dense: true,
              selected: path == _open,
              selectedTileColor: kAccent.withValues(alpha: 0.15),
              selectedColor: Theme.of(context).colorScheme.onSurface,
              leading: Icon(langOf(path) == null ? Icons.description_outlined : Icons.code, size: 18),
              title: Text(path.substring(slash + 1), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: slash > 0 ? Text(path.substring(0, slash), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.muted, fontSize: 11)) : null,
              onTap: () => setState(() {
                _openFile(path);
                _tab = 1;
              }),
              trailing: GlassMenuButton<String>(
                icon: Icon(Icons.more_horiz, size: 18, color: c.muted),
                onSelected: (a) => _fileMenu(path, a),
                items: () => [
                  GlassMenuItem('rename', tr('Переименовать'), icon: Icons.edit_outlined),
                  GlassMenuItem('delete', tr('Удалить'), icon: Icons.delete_outline, danger: true),
                ],
              ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _editorView() {
    final o = _open;
    final c = KColors.of(context);
    if (o == null) {
      return Center(child: Text(tr('Выбери файл слева или попроси Kimaro создать его.'), style: TextStyle(color: c.muted), textAlign: TextAlign.center));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        color: const Color(0xFF21252B),
        child: Row(children: [
          Expanded(child: Text(o, style: const TextStyle(color: Color(0xFFABB2BF), fontFamily: 'monospace', fontSize: 13), overflow: TextOverflow.ellipsis)),
          IconButton(
            tooltip: tr('Скопировать содержимое'),
            icon: const Icon(Icons.copy_rounded, size: 18, color: Color(0xFFABB2BF)),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _editor.text));
              _snack(tr('Скопировано'));
            },
          ),
        ]),
      ),
      Expanded(
        child: Container(
          color: const Color(0xFF282C34),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              controller: _editor,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              textAlignVertical: TextAlignVertical.top,
              cursorColor: kAccent,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.45, color: Color(0xFFABB2BF)),
              decoration: const InputDecoration(border: InputBorder.none, contentPadding: EdgeInsets.all(12), isCollapsed: true),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _chat() {
    final p = _p;
    final c = KColors.of(context);
    final msgs = p?.chat ?? const <Map<String, String>>[];
    return Column(children: [
      if (_undo != null)
        Material(
          color: kAccent.withValues(alpha: 0.12),
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.auto_fix_high),
            title: Text(tr('Kimaro изменил файлов: {0}', ['${_undo!.length}'])),
            trailing: TextButton(onPressed: _undoLast, child: Text(tr('Отменить'))),
          ),
        ),
      Expanded(
        child: msgs.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr('Опиши задачу: «сделай страницу входа», «найди ошибку в main.dart», «добавь тёмную тему».'),
                      style: TextStyle(color: c.muted), textAlign: TextAlign.center),
                ),
              )
            : ListView.builder(
                controller: _chatScroll,
                padding: const EdgeInsets.all(12),
                itemCount: msgs.length + (_sending ? 1 : 0),
                itemBuilder: (_, i) {
                  if (i == msgs.length) {
                    return Padding(padding: const EdgeInsets.all(8), child: Text(tr('Kimaro пишет код…'), style: TextStyle(color: c.muted)));
                  }
                  final m = msgs[i];
                  final mine = m['role'] == 'user';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      constraints: const BoxConstraints(maxWidth: 520),
                      decoration: BoxDecoration(
                        color: mine ? kAccent.withValues(alpha: 0.18) : c.muted.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: SelectableText(mine ? m['content']! : stripChanges(m['content']!)),
                    ),
                  );
                },
              ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                maxLength: 4000,
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                decoration: InputDecoration(
                  hintText: tr('Что сделать в проекте?'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              style: IconButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnAccent),
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.arrow_upward),
            ),
          ]),
        ),
      ),
    ]);
  }
}
