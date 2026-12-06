import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'main.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'voice_call_screen.dart';

class Conv {
  Conv({required this.id, required this.title, required this.updatedAt});
  final String id;
  String title;
  final DateTime updatedAt;
}

class ChatMsg {
  ChatMsg({this.id, required this.role, required this.content, this.system = false});
  int? id;
  final String role; // user | assistant
  final String content;
  final bool system; // служебное (лимит, ошибка) — не из базы
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<ChatMsg> _msgs = [];
  final List<Conv> _convs = [];
  String? _convId; // null = новый чат, создастся на сервере с первым сообщением
  bool _loading = true;
  bool _typing = false;
  int? _left;
  static const _prefKey = 'open_conversation_id';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    String? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getString(_prefKey);
    } catch (_) {}
    await _loadConvs();
    if (saved != null && _convs.any((c) => c.id == saved)) {
      _convId = saved;
    } else {
      _convId = _convs.isNotEmpty ? _convs.first.id : null;
    }
    await _loadHistory();
  }

  Future<void> _remember() async {
    try {
      final p = await SharedPreferences.getInstance();
      _convId == null ? await p.remove(_prefKey) : await p.setString(_prefKey, _convId!);
    } catch (_) {}
  }

  Future<void> _loadConvs() async {
    try {
      final rows = await supa.from('conversations').select('id, title, updated_at').order('updated_at', ascending: false).limit(200);
      _convs
        ..clear()
        ..addAll(rows.map((r) => Conv(
              id: r['id'] as String,
              title: r['title'] as String,
              updatedAt: DateTime.parse(r['updated_at'] as String),
            )));
      if (mounted) setState(() {});
    } catch (_) {}
  }

  String get _title {
    for (final c in _convs) {
      if (c.id == _convId) return c.title;
    }
    return 'Новый чат';
  }

  Future<void> _open(String? id) async {
    setState(() {
      _convId = id;
      _loading = true;
      _left = null;
    });
    _remember();
    await _loadHistory();
  }

  Future<void> _loadHistory() async {
    _msgs.clear();
    if (_convId == null) {
      _msgs.add(ChatMsg(role: 'assistant', content: 'Здарова, братан! 🤙 Как сам? Рассказывай, чё нового.', system: true));
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final rows = await supa
          .from('messages')
          .select('id, role, content')
          .eq('conversation_id', _convId!)
          .order('created_at', ascending: false)
          .limit(100);
      _msgs
        ..clear()
        ..addAll(rows.reversed.map((r) => ChatMsg(id: r['id'] as int, role: r['role'] as String, content: r['content'] as String)));
      if (_msgs.isEmpty) {
        _msgs.add(ChatMsg(role: 'assistant', content: 'Здарова, братан! 🤙 Как сам? Рассказывай, чё нового.', system: true));
      }
    } catch (_) {
      _msgs.add(ChatMsg(role: 'assistant', content: 'Не смог загрузить переписку, но базарить можем.', system: true));
    }
    if (mounted) setState(() => _loading = false);
    _toBottom();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 200,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _typing) return;
    _input.clear();
    final mine = ChatMsg(role: 'user', content: text);
    setState(() {
      _msgs.add(mine);
      _typing = true;
    });
    _toBottom();

    try {
      final res = await supa.functions
          .invoke('chat', body: {'message': text, 'conversation_id': _convId})
          .timeout(const Duration(seconds: 90));
      final data = res.data as Map<String, dynamic>;
      mine.id = data['user_message_id'] as int?;
      final newId = data['conversation_id'] as String?;
      final wasNew = newId != null && newId != _convId;
      if (newId != null) _convId = newId;
      _remember();
      _loadConvs();
      // Название чата придумывается в фоне — подтянем его чуть позже
      if (wasNew) Future.delayed(const Duration(seconds: 6), _loadConvs);
      setState(() {
        _msgs.add(ChatMsg(id: data['message_id'] as int?, role: 'assistant', content: data['reply'] as String));
        _left = data['left'] as int?;
      });
    } on FunctionException catch (e) {
      final details = e.details;
      final reply = details is Map && details['reply'] is String
          ? details['reply'] as String
          : 'Бля, что-то сломалось. Попробуй ещё раз.';
      setState(() => _msgs.add(ChatMsg(role: 'assistant', content: reply, system: true)));
      if (e.status == 429) setState(() => _left = 0);
    } catch (_) {
      setState(() => _msgs.add(ChatMsg(role: 'assistant', content: 'Нет связи, брат. Проверь интернет.', system: true)));
    } finally {
      if (mounted) setState(() => _typing = false);
      _toBottom();
    }
  }

  Future<void> _call() async {
    final id = await Navigator.of(context).push<String?>(
      MaterialPageRoute(builder: (_) => VoiceCallScreen(conversationId: _convId), fullscreenDialog: true),
    );
    await _loadConvs();
    if (id != null && id != _convId) {
      _open(id);
    } else {
      _loadHistory().then((_) => _toBottom());
    }
  }

  Widget _drawer() {
    return Drawer(
      backgroundColor: kSurface,
      child: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
                onPressed: () {
                  Navigator.pop(context);
                  _open(null);
                },
                icon: const Icon(Icons.add),
                label: const Text('Новый чат'),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text('Твои чаты', style: TextStyle(color: Colors.white54))),
          ),
          Expanded(
            child: _convs.isEmpty
                ? const Center(child: Text('Пока пусто', style: TextStyle(color: Colors.white38)))
                : ListView.builder(
                    itemCount: _convs.length,
                    itemBuilder: (_, i) {
                      final c = _convs[i];
                      return ListTile(
                        selected: c.id == _convId,
                        selectedTileColor: Colors.white10,
                        selectedColor: kAccent,
                        title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () {
                          Navigator.pop(context);
                          if (c.id != _convId) _open(c.id);
                        },
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (a) => a == 'rename' ? _rename(c) : _delete(c),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rename', child: Text('Переименовать')),
                            PopupMenuItem(value: 'delete', child: Text('Удалить', style: TextStyle(color: Colors.redAccent))),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }

  Future<void> _rename(Conv c) async {
    final ctrl = TextEditingController(text: c.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Название чата'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 80),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Сохранить')),
        ],
      ),
    );
    if (title == null || title.isEmpty || title == c.title) return;
    try {
      await supa.from('conversations').update({'title': title}).eq('id', c.id);
      setState(() => c.title = title);
    } catch (_) {
      _snack('Не переименовалось, попробуй ещё раз');
    }
  }

  Future<void> _delete(Conv c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить чат?'),
        content: Text('«${c.title}» и вся переписка в нём удалятся навсегда.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supa.from('conversations').delete().eq('id', c.id);
      setState(() => _convs.removeWhere((x) => x.id == c.id));
      if (c.id == _convId) _open(null);
    } catch (_) {
      _snack('Не удалилось, попробуй ещё раз');
    }
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _onLongPress(ChatMsg m) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: kSurface,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.copy), title: const Text('Скопировать'), onTap: () => Navigator.pop(context, 'copy')),
          if (m.role == 'assistant' && m.id != null)
            ListTile(
              leading: const Icon(Icons.flag_outlined, color: Colors.redAccent),
              title: const Text('Пожаловаться на ответ'),
              onTap: () => Navigator.pop(context, 'report'),
            ),
        ]),
      ),
    );
    if (!mounted) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.content));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Скопировал')));
    } else if (action == 'report') {
      try {
        await supa.from('reports').insert({'user_id': supa.auth.currentUser!.id, 'message_id': m.id, 'reason': 'user_report'});
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Жалоба отправлена, разберёмся')));
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не отправилось, попробуй позже')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: _drawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
          Text(_typing ? 'печатает…' : 'Кореш на связи',
              style: TextStyle(fontSize: 12, color: _typing ? kAccent : Colors.white54)),
        ]),
        actions: [
          if (!kIsWeb) // голос в браузере — следующим этапом (нужен Web Audio)
            IconButton(
              tooltip: 'Позвонить корешу',
              icon: const Icon(Icons.call),
              onPressed: _typing ? null : _call,
            ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              final cleared = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const SettingsScreen()));
              if (cleared == true) {
                await _loadConvs();
                _open(null);
              }
            },
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                  itemCount: _msgs.length + (_typing ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == _msgs.length) return const _TypingBubble();
                    final m = _msgs[i];
                    return _Bubble(msg: m, onLongPress: () => _onLongPress(m));
                  },
                ),
        ),
        if (_left != null && _left! <= 5)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(_left == 0 ? 'Лимит на сегодня всё' : 'Осталось сообщений сегодня: $_left',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 4000,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'Напиши корешу…', counterText: ''),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                onPressed: _typing ? null : _send,
                icon: const Icon(Icons.send_rounded),
                style: IconButton.styleFrom(backgroundColor: kAccent, foregroundColor: Colors.black),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.msg, required this.onLongPress});
  final ChatMsg msg;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final mine = msg.role == 'user';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
          decoration: BoxDecoration(
            color: mine ? kMyBubble : kBotBubble,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
          ),
          child: SelectableText(msg.content, style: const TextStyle(fontSize: 16, height: 1.35)),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: kBotBubble, borderRadius: BorderRadius.circular(18)),
        child: const Text('Кореш печатает…', style: TextStyle(color: Colors.white54, fontStyle: FontStyle.italic)),
      ),
    );
  }
}
