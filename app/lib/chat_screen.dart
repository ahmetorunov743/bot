import 'account_sheet.dart';
import 'glass.dart';
import 'dart:async';
import 'dart:typed_data' show BytesBuilder;
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'attachments.dart';
import 'config.dart';
import 'file_preview.dart';
import 'files.dart';
import 'main.dart';
import 'obd.dart';
import 'plugin_actions.dart';
import 'plugins_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'tts_player.dart';
import 'url_clean.dart';
import 'visuals.dart';
import 'sfx.dart';
import 'support.dart';
import 'trial_reminder.dart';
import 'voice_call_screen.dart';
import 'i18n.dart';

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
  late final List<Segment> segments = role == 'assistant' ? parseSegments(content) : [TextSeg(content)];
}

List<String> get _hello => [
  tr('Чё нового?'),
  tr('О чём поговорим?'),
  tr('Как сам, брат?'),
  tr('Рассказывай, чё как'),
  tr('Чем помочь?'),
  tr('Есть движ?'),
  tr('Чё по планам?'),
  tr('Погнали, я на связи'),
];

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _scaffold = GlobalKey<ScaffoldState>();
  final List<ChatMsg> _msgs = [];
  final List<Conv> _convs = [];
  final _tts = FlutterTts(); // запасной голос телефона, если живой недоступен
  final _player = PcmPlayer(); // живой голос с сервера
  int _speakRun = 0; // номер текущей озвучки: новая/стоп отменяют старую
  final _stt = SpeechToText();
  String? _convId; // null = новый чат, создастся на сервере с первым сообщением
  bool _loading = true;
  bool _typing = false;
  bool _listening = false; // идёт запись голоса (диктовка)
  bool _sttReady = false;
  String _recBefore = ''; // что было в поле до записи (для «удалить»)
  String _recBase = ''; // уже распознанный текст прошлых кусков записи
  DateTime? _recStart;
  Timer? _recTimer;
  bool _recRestarting = false;
  static const _recMax = Duration(minutes: 30);
  // Остановка ответа: номер текущей отправки и что отправили
  int _sendRun = 0;
  ChatMsg? _pendingMsg;
  String _pendingText = '';
  final _atts = <PendingAtt>[]; // выбранные, ещё не отправленные вложения
  List<PendingAtt> _pendingAtts = const [];
  int? _left;
  String? _speakingKey; // что сейчас озвучивается
  String _name = '';
  String _hi = _hello[math.Random().nextInt(_hello.length)];
  static const _prefKey = 'open_conversation_id';

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
    chatDraft.addListener(_takeDraft);
    _initTts();
    _init();
    Sfx.warmUp();
  }

  /// Текст из сканера OBD2: новый чат и черновик в поле ввода (отправляет сам пользователь)
  Future<void> _takeDraft() async {
    final t = chatDraft.value;
    if (t == null || !mounted) return;
    chatDraft.value = null;
    await _open(null);
    if (!mounted) return;
    _input.text = t;
    _input.selection = TextSelection.collapsed(offset: t.length);
  }

  @override
  void dispose() {
    chatDraft.removeListener(_takeDraft);
    _speakRun++;
    _player.dispose();
    _tts.stop();
    _listening = false;
    _recTimer?.cancel();
    _stt.cancel();
    super.dispose();
  }

  Future<void> _initTts() async {
    try {
      await _tts.setLanguage(const {'en': 'en-US', 'ru': 'ru-RU', 'ar': 'ar', 'hi': 'hi-IN'}[appLang.value] ?? 'en-US');
      await _tts.setSpeechRate(kIsWeb ? 1.0 : 0.5);
      _tts.setCompletionHandler(() => mounted ? setState(() => _speakingKey = null) : null);
      _tts.setCancelHandler(() => mounted ? setState(() => _speakingKey = null) : null);
      _tts.setErrorHandler((_) => mounted ? setState(() => _speakingKey = null) : null);
    } catch (_) {}
  }

  Future<void> _init() async {
    String? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getString(_prefKey);
    } catch (_) {}
    _loadName();
    _finishGithub();
    await _loadConvs();
    if (saved != null && _convs.any((c) => c.id == saved)) {
      _convId = saved;
    } else {
      _convId = null; // по умолчанию — чистый экран, Кореш ждёт первого слова
    }
    await _loadHistory();
  }

  /// Вернулись на сайт после подключения GitHub (через gh.html): ?ghcode=…&ghstate=… → сервер проверит, что state выписан нам
  Future<void> _finishGithub() async {
    if (!kIsWeb) return;
    final q = Uri.base.queryParameters;
    for (final (key, name) in [('figma', 'Figma'), ('spotify', 'Spotify')]) {
      final v = q[key];
      if (v != null) {
        cleanBrowserUrl();
        _snack(v == 'ok' ? tr('{0} подключён ✅', [name]) : tr('Не получилось подключить {0}', [name]));
        return;
      }
    }
    final dr = q['drive'];
    if (dr != null) {
      cleanBrowserUrl();
      _snack(dr == 'ok' ? tr('Google Диск подключён ✅ Теперь выбери файлы: Плагины → Google Диск.') : tr('Не получилось подключить Google Диск'));
      return;
    }
    final code = q['ghcode'], state = q['ghstate'];
    if (code == null || state == null) return;
    cleanBrowserUrl();
    try {
      final res = await supa.functions.invoke('github', body: {'action': 'finish', 'code': code, 'state': state});
      final login = (res.data as Map)['login'];
      _snack(tr('GitHub подключён{0} ✅', [login != null ? ' как @$login' : '']));
    } on FunctionException catch (e) {
      final d = e.details;
      _snack(d is Map && d['reply'] is String ? d['reply'] as String : tr('GitHub не подключился'));
    } catch (_) {
      _snack(tr('GitHub не подключился'));
    }
  }

  Future<void> _loadName() async {
    try {
      final p = await supa.from('profiles').select('name').eq('id', supa.auth.currentUser!.id).maybeSingle();
      if (mounted) setState(() => _name = (p?['name'] as String?) ?? '');
    } catch (_) {}
  }

  Future<void> _remember() async {
    try {
      final p = await SharedPreferences.getInstance();
      _convId == null ? await p.remove(_prefKey) : await p.setString(_prefKey, _convId!);
    } catch (_) {}
  }

  Future<void> _loadConvs() async {
    try {
      final rows = await supa.from('conversations').select('id, title, updated_at').eq('kind', 'chat').order('updated_at', ascending: false).limit(200);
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
    return tr('Кореш');
  }

  Future<void> _open(String? id) async {
    _stopSpeaking();
    setState(() {
      _convId = id;
      _loading = true;
      _left = null;
      _hi = _hello[math.Random().nextInt(_hello.length)];
    });
    _remember();
    await _loadHistory();
  }

  Future<void> _loadHistory() async {
    _msgs.clear();
    if (_convId == null) {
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
    } catch (_) {
      _msgs.add(ChatMsg(role: 'assistant', content: tr('Не смог загрузить переписку, но базарить можем.'), system: true));
    }
    if (mounted) setState(() => _loading = false);
    _toBottom();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 200, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send([String? override]) async {
    if (_listening) {
      // отправили посреди записи — запись заканчиваем
      Sfx.send();
      _listening = false;
      _recTimer?.cancel();
      _stt.stop().catchError((_) {});
    }
    final text = (override ?? _input.text).trim();
    if (_typing) return;
    if (_atts.any((a) => !a.ready && !a.failed)) {
      _snack(tr('Секунду, файлы ещё грузятся ⏳'));
      return;
    }
    final sentAtts = _atts.where((a) => a.ready && !a.failed).toList();
    if (text.isEmpty && sentAtts.isEmpty) return;
    // Набрали «да»/«нет», а бот ждёт подтверждения действия — жмём кнопку карточки, а не шлём сообщение
    final yn = sentAtts.isEmpty ? yesNo(text) : null;
    if (yn != null) {
      final last = _msgs.lastWhere((m) => m.role == 'assistant', orElse: () => ChatMsg(role: 'assistant', content: ''));
      final pend = last.segments.whereType<ConfirmSeg>().toList();
      if (pend.isNotEmpty) {
        try {
          final row = await loadAction(pend.last.id);
          if (row != null && row['status'] == 'pending') {
            _input.clear();
            confirmBus.value = (pend.last.id, yn);
            confirmBus.value = null;
            return;
          }
        } catch (_) {}
      }
    }
    _input.clear();
    _atts.clear();
    final mine = ChatMsg(role: 'user', content: [text, ...sentAtts.map(attMarker)].where((x) => x.isNotEmpty).join('\n\n'));
    _pendingAtts = sentAtts;
    final run = ++_sendRun;
    final convAtSend = _convId;
    _pendingMsg = mine;
    _pendingText = text;
    setState(() {
      _msgs.add(mine);
      _typing = true;
    });
    _toBottom();
    bool alive() => mounted && run == _sendRun;

    try {
      final res = await supa.functions.invoke('chat', body: {
        'message': text,
        'conversation_id': convAtSend,
        'lang': appLang.value,
        if (sentAtts.isNotEmpty) 'attachments': [for (final a in sentAtts) {'path': a.path, 'name': a.name}],
      }).timeout(const Duration(seconds: 240)); // документы через скиллы собираются до ~2 минут
      final data = res.data as Map<String, dynamic>;
      if (!alive()) {
        // Юзер нажал «стоп»: ответ не показываем и стираем пару из истории
        _discardStopped(data, convAtSend);
        return;
      }
      mine.id = data['user_message_id'] as int?;
      final newId = data['conversation_id'] as String?;
      final wasNew = newId != null && newId != _convId;
      if (newId != null) _convId = newId;
      _remember();
      _loadConvs();
      if (wasNew) Future.delayed(const Duration(seconds: 6), _loadConvs); // название придумывается в фоне
      setState(() {
        _msgs.add(ChatMsg(id: data['message_id'] as int?, role: 'assistant', content: data['reply'] as String));
        _left = data['left'] as int?;
      });
    } on FunctionException catch (e) {
      if (!alive()) return;
      final details = e.details;
      final reply = serverError(details, tr('Бля, что-то сломалось. Попробуй ещё раз.'));
      setState(() => _msgs.add(ChatMsg(role: 'assistant', content: reply, system: true)));
      if (e.status == 429) setState(() => _left = 0);
      if (e.status == 401) supa.auth.signOut();
    } catch (_) {
      if (!alive()) return;
      setState(() => _msgs.add(ChatMsg(role: 'assistant', content: tr('Нет связи, брат. Проверь интернет.'), system: true)));
    } finally {
      if (alive()) {
        _pendingMsg = null;
        setState(() => _typing = false);
        _toBottom();
      }
    }
  }

  /// Кнопка «стоп»: перестаём ждать ответ, сообщение возвращается в поле — можно поправить и отправить заново
  void _stopSending() {
    if (!_typing) return;
    _sendRun++;
    final m = _pendingMsg;
    _pendingMsg = null;
    setState(() {
      if (m != null) _msgs.remove(m);
      _typing = false;
      if (_input.text.trim().isEmpty) {
        _input.text = _pendingText;
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
      }
      // Вложения возвращаются в полоску — можно отправить заново
      if (_atts.isEmpty) _atts.addAll(_pendingAtts);
    });
  }

  /// Сервер уже успел ответить на остановленное сообщение — убираем эту пару (и пустой новый чат)
  Future<void> _discardStopped(Map<String, dynamic> data, String? convAtSend) async {
    try {
      final ids = [data['user_message_id'], data['message_id']].whereType<int>().toList();
      if (ids.isNotEmpty) await supa.from('messages').delete().inFilter('id', ids);
      final conv = data['conversation_id'] as String?;
      if (convAtSend == null && conv != null) {
        await supa.from('conversations').delete().eq('id', conv);
        _loadConvs();
      }
    } catch (_) {}
  }

  // ---------- Озвучка ----------
  /// Режем текст на куски по предложениям (каждый кусок озвучивается отдельно, следующий грузится заранее)
  static List<String> _chunks(String text, {int size = 600, int first = 220}) {
    final parts = RegExp(r'[^.!?…\n]+[.!?…]*\s*').allMatches(text).map((m) => m.group(0)!).toList();
    final out = <String>[];
    var cur = '';
    // первый кусок короткий: озвучка начинается почти сразу, остальное догружается фоном
    int limit() => out.isEmpty ? first : size;
    for (var p in parts) {
      while (p.length > limit()) {
        out.add(p.substring(0, limit()));
        p = p.substring(limit());
      }
      if ((cur + p).length > limit() && cur.trim().isNotEmpty) {
        out.add(cur.trim());
        cur = '';
      }
      cur += p;
    }
    if (cur.trim().isNotEmpty) out.add(cur.trim());
    return out;
  }

  /// Запрос озвучки куска. Стартует сразу (можно заранее), байты копятся, пока плеер не возьмёт.
  /// Сервер отдаёт сырой PCM16 24 кГц потоком — первый звук через секунду-две, а не после всей генерации.
  Stream<Uint8List> _voiceStream(String text) {
    final ctrl = StreamController<Uint8List>();
    () async {
      final client = http.Client();
      try {
        final token = supa.auth.currentSession?.accessToken;
        if (token == null) throw 'no session';
        final req = http.Request('POST', Uri.parse('$supabaseUrl/functions/v1/tts'))
          ..headers.addAll({'Authorization': 'Bearer $token', 'apikey': supabaseAnonKey, 'Content-Type': 'application/json'})
          ..body = jsonEncode({'text': text, 'stream': true});
        final res = await client.send(req).timeout(const Duration(seconds: 30));
        if (res.statusCode != 200 || !(res.headers['content-type'] ?? '').contains('octet-stream')) throw 'tts ${res.statusCode}';
        // Сеть режет поток где попало. PCM16 = 2 байта на отсчёт: кусок нечётной длины сдвигал
        // все следующие отсчёты на байт — вместо голоса шёл треск. Лишний байт переносим в следующий кусок.
        int? odd;
        await for (final raw in res.stream) {
          if (ctrl.isClosed) break;
          var b = raw is Uint8List ? raw : Uint8List.fromList(raw);
          if (odd != null) {
            b = Uint8List(b.length + 1)
              ..[0] = odd
              ..setRange(1, b.length + 1, b);
            odd = null;
          }
          if (b.length.isOdd) {
            odd = b.last;
            b = Uint8List.sublistView(b, 0, b.length - 1);
          }
          if (b.isNotEmpty) ctrl.add(b);
        }
      } catch (e) {
        if (!ctrl.isClosed) ctrl.addError(e);
      } finally {
        client.close();
        if (!ctrl.isClosed) await ctrl.close();
      }
    }();
    return ctrl.stream;
  }

  /// Ждём первые байты: null — живой голос недоступен (лимит/сеть), иначе поток с самого начала
  static Future<Stream<Uint8List>?> _firstAudio(Stream<Uint8List> s) async {
    final it = StreamIterator(s);
    try {
      if (!await it.moveNext().timeout(const Duration(seconds: 30))) return null;
    } catch (_) {
      return null;
    }
    // Запас ~0,4 с перед стартом: если сеть притормозит, звук не заикается
    final head = BytesBuilder(copy: false)..add(it.current);
    var more = true;
    try {
      while (head.length < 24000 * 2 * 0.4 && (more = await it.moveNext().timeout(const Duration(seconds: 8)))) {
        head.add(it.current);
      }
    } catch (_) {
      more = false;
    }
    final first = head.takeBytes();
    Stream<Uint8List> all() async* {
      yield first;
      if (!more) return;
      try {
        while (await it.moveNext()) {
          yield it.current;
        }
      } catch (_) {/* обрыв — доиграем, что пришло */}
    }

    return all();
  }

  Future<void> _speak(String key, String text) async {
    if (_speakingKey == key) return _stopSpeaking();
    _player.warmUp();
    final run = ++_speakRun;
    await _player.stop();
    await _tts.stop();
    final t = text.trim();
    if (t.isEmpty) return;
    setState(() => _speakingKey = key);
    final chunks = _chunks(t.length > 6000 ? t.substring(0, 6000) : t);
    bool alive() => mounted && run == _speakRun;
    try {
      var next = _voiceStream(chunks.first);
      for (var i = 0; i < chunks.length; i++) {
        final cur = await _firstAudio(next);
        if (!alive()) return;
        if (cur == null) {
          // Живой голос недоступен (лимит/сеть) — дочитываем голосом телефона
          if (i == 0) _snack(tr('Живой голос щас недоступен — читаю голосом телефона'));
          await _tts.speak(chunks.sublist(i).join(' '));
          return; // _speakingKey сбросит completion handler
        }
        // следующий кусок заказываем, пока играет текущий
        if (i + 1 < chunks.length) next = _voiceStream(chunks[i + 1]);
        await _player.playStream(cur, 24000);
        if (!alive()) return;
      }
    } catch (_) {
      if (alive()) _snack(tr('Озвучка недоступна на этом устройстве'));
    }
    if (alive()) setState(() => _speakingKey = null);
  }

  void _stopSpeaking() {
    _speakRun++;
    _player.stop();
    _tts.stop();
    if (mounted) setState(() => _speakingKey = null);
  }

  // ---------- Голосовой ввод ----------
  /// Диктовка: пишет голос сколько угодно (до 30 минут), текст появляется в поле.
  /// Сам ничего не отправляет — юзер жмёт «отправить», «стоп» или «удалить».
  Future<void> _toggleMic() async {
    if (_listening) return _stopRecording();
    _stopSpeaking();
    if (!_sttReady) {
      try {
        _sttReady = await _stt.initialize(
          onStatus: (s) {
            // Телефон сам обрывает распознавание на паузах — тихо перезапускаем, пока идёт запись
            if ((s == 'done' || s == 'notListening') && _listening) _restartListen();
          },
          onError: (e) {
            if (!_listening) return;
            if (e.permanent && e.errorMsg != 'error_no_match' && e.errorMsg != 'error_speech_timeout') {
              _stopRecording();
              _snack(tr('Микрофон отвалился, запись остановлена'));
            } else {
              _restartListen();
            }
          },
        );
      } catch (_) {
        _sttReady = false;
      }
      if (!_sttReady) {
        Sfx.error();
        _snack(kIsWeb ? tr('Браузер не умеет распознавать голос. Попробуй Chrome.') : tr('Нет доступа к микрофону или распознаванию речи'));
        return;
      }
    }
    _recBefore = _input.text;
    _recBase = _input.text.trim();
    _recStart = DateTime.now();
    _recTimer?.cancel();
    _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_listening) return;
      if (DateTime.now().difference(_recStart!) >= _recMax) {
        _stopRecording();
        _snack(tr('Запись — максимум 30 минут. Текст в поле, можно отправлять.'));
      } else {
        setState(() {});
      }
    });
    Sfx.micOn();
    setState(() => _listening = true);
    await _listenChunk();
  }

  Future<void> _listenChunk() async {
    if (!_listening) return;
    try {
      await _stt.listen(
        listenOptions: SpeechListenOptions(
          localeId: const {'en': 'en_US', 'ru': 'ru_RU', 'ar': 'ar_EG', 'hi': 'hi_IN'}[appLang.value] ?? 'en_US',
          partialResults: true,
          cancelOnError: false,
          autoPunctuation: true,
          listenMode: ListenMode.dictation,
          listenFor: _recMax,
          pauseFor: const Duration(seconds: 60),
        ),
        onResult: (r) {
          if (!_listening) return;
          final words = r.recognizedWords.trim();
          final t = [_recBase, words].where((x) => x.isNotEmpty).join(' ');
          _input.text = t;
          _input.selection = TextSelection.collapsed(offset: t.length);
          if (r.finalResult) _recBase = t;
        },
      );
    } catch (_) {
      _restartListen();
    }
  }

  void _restartListen() {
    if (_recRestarting || !_listening) return;
    _recRestarting = true;
    Future.delayed(const Duration(milliseconds: 350), () async {
      _recRestarting = false;
      if (!_listening || !mounted || _stt.isListening) return;
      _recBase = _input.text.trim(); // всё, что уже распознано, остаётся
      await _listenChunk();
    });
  }

  /// discard — «удалить»: вернуть поле как было до записи. send — сразу отправить.
  Future<void> _stopRecording({bool discard = false, bool send = false}) async {
    if (!_listening) return;
    setState(() => _listening = false);
    _recTimer?.cancel();
    try {
      await _stt.stop();
    } catch (_) {}
    if (discard) {
      _input.text = _recBefore;
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
    }
    if (send && _input.text.trim().isNotEmpty) {
      Sfx.send();
      _send();
    }
  }

  String get _recClock {
    final d = _recStart == null ? Duration.zero : DateTime.now().difference(_recStart!);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ---------- Прочее ----------
  Future<void> _call() async {
    _stopSpeaking(); // звонку нужен динамик целиком
    Sfx.callStart();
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

  Future<void> _openSettings() async {
    _scaffold.currentState?.closeDrawer();
    final cleared = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    if (!mounted) return;
    _loadName();
    if (cleared == true) {
      await _loadConvs();
      _open(null);
    }
  }

  Future<void> _attach() async {
    final room = kMaxAttachments - _atts.length;
    if (room <= 0) {
      _snack(tr('За раз — до {0} файлов, брат', [kMaxAttachments]));
      return;
    }
    final picked = await pickAttachments(context, room: room, onError: _snack);
    if (picked.isEmpty || !mounted) return;
    setState(() => _atts.addAll(picked));
    for (final a in picked) {
      uploadAtt(a).catchError((_) => a.failed = true).whenComplete(() {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _rename(Conv c) async {
    final ctrl = TextEditingController(text: c.title);
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Название чата')),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 80),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    if (title == null || title.isEmpty || title == c.title) return;
    try {
      await supa.from('conversations').update({'title': title}).eq('id', c.id);
      setState(() => c.title = title);
    } catch (_) {
      _snack(tr('Не переименовалось, попробуй ещё раз'));
    }
  }

  Future<void> _delete(Conv c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Удалить чат?')),
        content: Text(tr('«{0}» и вся переписка в нём удалятся навсегда.', [c.title])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Удалить'), style: TextStyle(color: kDanger))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supa.from('conversations').delete().eq('id', c.id);
      setState(() => _convs.removeWhere((x) => x.id == c.id));
      if (c.id == _convId) _open(null);
    } catch (_) {
      _snack(tr('Не удалилось, попробуй ещё раз'));
    }
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack(tr('Скопировал'));
  }

  Future<void> _report(ChatMsg m) => showSupportSheet(context, messageId: m.id);

  Future<void> _download(FileSeg f) async {
    try {
      final path = await saveGeneratedFile(f);
      if (path == null || path.isEmpty) return; // передумал в окне сохранения
      _snack(kIsWeb ? tr('Скачал {0}', [f.name]) : tr('Сохранил {0} 👌', [f.name]));
    } catch (_) {
      _snack(tr('Не получилось сохранить файл'));
    }
  }

  // ---------- UI ----------
  Widget _drawer() {
    final k = KColors.of(context);
    final email = supa.auth.currentUser?.email ?? '';
    Widget item(IconData icon, String label, VoidCallback onTap, {String? badge}) => ListTile(
          leading: Icon(icon),
          title: Text(label, style: const TextStyle(fontSize: 16)),
          trailing: badge == null
              ? null
              : Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: k.muted.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                  child: Text(badge, style: TextStyle(fontSize: 11, color: k.muted)),
                ),
          onTap: onTap,
        );
    return Drawer(
      width: math.min(320, MediaQuery.of(context).size.width * 0.85),
      child: SafeArea(
        child: Stack(children: [
        Column(children: [
          // Новогоднее: гирлянда сверху (до 22 января)
          if (festiveNow) const SizedBox(height: 26, width: double.infinity, child: XmasGarland()) else const SizedBox(height: 8),
          XmasTile(
            kind: XmasKind.snow,
            child: item(Icons.edit_square, tr('Новый чат'), () {
              _scaffold.currentState?.closeDrawer();
              _open(null);
            }),
          ),
          XmasTile(
            kind: XmasKind.garland,
            child: item(Icons.extension_outlined, tr('Плагины'), () {
              _scaffold.currentState?.closeDrawer();
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PluginsScreen()));
            }),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: Divider()),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text(tr('Чаты'), style: TextStyle(color: k.muted, fontSize: 13))),
          ),
          Expanded(
            child: _convs.isEmpty
                ? Center(child: Text(tr('Пока пусто'), style: TextStyle(color: k.muted)))
                : ListView.builder(
                    itemCount: _convs.length,
                    itemBuilder: (_, i) {
                      final c = _convs[i];
                      final sel = c.id == _convId;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: ListTile(
                          dense: true,
                          selected: sel,
                          shape: smooth(20),
                          selectedTileColor: kAccent.withValues(alpha: 0.15),
                          selectedColor: Theme.of(context).colorScheme.onSurface,
                          title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                          onTap: () {
                            _scaffold.currentState?.closeDrawer();
                            if (!sel) _open(c.id);
                          },
                          trailing: GlassMenuButton<String>(
                            icon: Icon(Icons.more_horiz, size: 20, color: k.muted),
                            onSelected: (a) => a == 'rename' ? _rename(c) : _delete(c),
                            items: () => [
                              GlassMenuItem('rename', tr('Переименовать'), icon: Icons.edit_outlined),
                              GlassMenuItem('delete', tr('Удалить'), icon: Icons.delete_outline, danger: true),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const Divider(),
          ListTile(
            onTap: () {
              _scaffold.currentState?.closeDrawer();
              showAccountSheet(context, name: _name, onSettings: _openSettings);
            },
            leading: CircleAvatar(
              backgroundColor: kAccent,
              foregroundColor: kOnAccent,
              child: Text(_name.isEmpty ? '🤙' : _name.characters.first.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            title: Text(_name.isEmpty ? tr('Профиль') : _name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.muted, fontSize: 12)),
            trailing: Icon(Icons.chevron_right, color: k.muted),
          ),
        ]),
          if (festiveNow) const Positioned.fill(child: XmasSnowfall()),
        ]),
      ),
    );
  }

  Widget _empty() {
    final k = KColors.of(context);
    return Stack(children: [
      const Positioned.fill(child: Aurora()),
      Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const KoreshOrb(size: 110),
          const SizedBox(height: 26),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            child: Text(_hi, key: ValueKey(_hi), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 8),
          Text(_name.isEmpty ? tr('Пиши или жми микрофон') : tr('{0}, пиши или жми микрофон', [_name]), style: TextStyle(color: k.muted)),
        ]),
      ),
    ]);
  }

  Widget _composer() {
    final k = KColors.of(context);
    final hasText = _input.text.trim().isNotEmpty || _atts.isNotEmpty;
    Widget right;
    if (_listening) {
      // Идёт запись: стоп (текст остаётся для правки) и отправить
      right = Row(mainAxisSize: MainAxisSize.min, children: [
        _roundBtn(Icons.stop_rounded, () => _stopRecording(), bg: k.card, fg: kDanger, tooltip: tr('Остановить запись')),
        const SizedBox(width: 6),
        _roundBtn(Icons.arrow_upward_rounded, hasText ? () => _stopRecording(send: true) : null, tooltip: tr('Отправить')),
      ]);
    } else if (_typing) {
      // Ждём ответ: можно остановить и переписать
      right = _roundBtn(Icons.stop_rounded, _stopSending, bg: Theme.of(context).colorScheme.onSurface,
          fg: Theme.of(context).colorScheme.surface, tooltip: tr('Остановить'));
    } else if (hasText) {
      right = Row(mainAxisSize: MainAxisSize.min, children: [
        _MicButton(listening: false, onTap: _toggleMic),
        const SizedBox(width: 6),
        _roundBtn(Icons.arrow_upward_rounded, _send, tooltip: tr('Отправить')),
      ]);
    } else {
      right = Row(mainAxisSize: MainAxisSize.min, children: [
        _MicButton(listening: false, onTap: _toggleMic),
        const SizedBox(width: 6),
        // Звонок — внизу, рядом с микрофоном
        VoiceModeButton(onTap: _call, tooltip: tr('Голосовой режим')),
      ]);
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_atts.isNotEmpty && !_listening)
            PendingStrip(
              items: _atts,
              onRemove: (a) {
                setState(() => _atts.remove(a));
                // Убрали до отправки — стираем и из хранилища
                if (a.path != null) supa.storage.from('uploads').remove([a.path!]).catchError((_) => <FileObject>[]);
              },
            ),
          if (_listening)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                const SizedBox(width: 8),
                _RecDot(),
                const SizedBox(width: 8),
                Text(tr('Запись  {0}', [_recClock]), style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 8),
                Expanded(child: Text(tr('говори сколько нужно, потом жми ↑'), style: TextStyle(color: k.muted, fontSize: 12), overflow: TextOverflow.ellipsis)),
              ]),
            ),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (_listening)
              _roundBtn(Icons.delete_outline_rounded, () => _stopRecording(discard: true), bg: k.card, fg: kDanger, tooltip: tr('Удалить запись'))
            else
              _roundBtn(Icons.add, _attach, bg: k.card, fg: Theme.of(context).colorScheme.onSurface, tooltip: tr('Прикрепить')),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 6,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: _listening ? tr('Говори, я записываю…') : tr('Сообщение'),
                  counterText: '',
                  fillColor: k.card,
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 6),
            right,
          ]),
        ]),
      ),
    );
  }

  Widget _roundBtn(IconData icon, VoidCallback? onTap, {Color? bg, Color? fg, String? tooltip}) => _roundBtnImpl(icon, onTap, bg ?? kAccent, fg ?? kOnAccent, tooltip);

  Widget _roundBtnImpl(IconData icon, VoidCallback? onTap, Color bg, Color fg, String? tooltip) => Tooltip(
        message: tooltip ?? '',
        child: Material(
          color: onTap == null ? bg.withValues(alpha: 0.4) : bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 44, height: 44, child: Icon(icon, color: fg)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      key: _scaffold,
      drawer: _drawer(),
      onDrawerChanged: (open) {
        if (open) _loadConvs();
      },
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.menu_rounded), tooltip: tr('Меню'), onPressed: () => _scaffold.currentState?.openDrawer()),
        title: Column(children: [
          Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
          if (_typing) Text(tr('печатает…'), style: TextStyle(fontSize: 12, color: kOrange)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: Stack(children: [
            Positioned.fill(child: _messages()),
            // Пока Кореш думает или говорит — снизу гуляет сияние
            Positioned(left: 0, right: 0, bottom: 0, child: AuroraGlow(active: _typing || _speakingKey != null, height: 200)),
          ]),
        ),
        const TrialReminder(),
        // Цифр не показываем: только «лимит на сейчас закончился»
        if (_left == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(tr('Лимит на сейчас закончился'), style: TextStyle(color: k.muted, fontSize: 12)),
          ),
        _composer(),
      ]),
    );
  }

  Widget _messages() {
    return _loading
              ? const Center(child: CircularProgressIndicator())
              : (_msgs.isEmpty && !_typing)
                  ? _empty()
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                      itemCount: _msgs.length + (_typing ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i == _msgs.length) return const _TypingBubble();
                        final m = _msgs[i];
                        return m.role == 'user'
                            ? _UserBubble(msg: m, onCopy: () => _copy(splitUserMessage(m.content).$1))
                            : _BotMessage(
                                msg: m,
                                index: i,
                                speakingKey: _speakingKey,
                                onSpeak: _speak,
                                onCopy: _copy,
                                onReport: m.id == null ? null : () => _report(m),
                                onDownload: _download,
                              );
                      },
                    );
  }
}

/// Мигающая красная точка «идёт запись»
class _RecDot extends StatefulWidget {
  @override
  State<_RecDot> createState() => _RecDotState();
}

class _RecDotState extends State<_RecDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.25, end: 1.0).animate(_c),
        child: Container(width: 10, height: 10, decoration: const BoxDecoration(color: kDanger, shape: BoxShape.circle)),
      );
}

class _MicButton extends StatefulWidget {
  const _MicButton({required this.listening, required this.onTap});
  final bool listening;
  final VoidCallback? onTap;

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Container(
        decoration: widget.listening
            ? BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: kOrange.withValues(alpha: 0.6), blurRadius: 8 + 14 * _c.value)])
            : null,
        child: child,
      ),
      child: Material(
        color: widget.listening ? kOrange : kAccent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: widget.onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(widget.listening ? Icons.stop_rounded : Icons.mic_none_rounded, color: widget.listening ? Colors.white : kOnAccent),
          ),
        ),
      ),
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.msg, required this.onCopy});
  final ChatMsg msg;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final (text, atts) = splitUserMessage(msg.content);
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onLongPress: onCopy,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (atts.isNotEmpty) SentAttachments(items: atts),
            if (atts.isNotEmpty && text.isNotEmpty) const SizedBox(height: 6),
            if (text.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                constraints: BoxConstraints(maxWidth: math.min(560, MediaQuery.of(context).size.width * 0.8)),
                decoration: ShapeDecoration(color: k.myBubble, shape: smooth(26)),
                child: SelectableText(text, style: TextStyle(fontSize: 16, height: 1.35, color: k.onMyBubble)),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Ответ Кореша: текст, блоки кода (копируются и озвучиваются отдельно), файлы для скачивания.
class _BotMessage extends StatelessWidget {
  const _BotMessage({
    required this.msg,
    required this.index,
    required this.speakingKey,
    required this.onSpeak,
    required this.onCopy,
    required this.onReport,
    required this.onDownload,
  });
  final ChatMsg msg;
  final int index;
  final String? speakingKey;
  final Future<void> Function(String key, String text) onSpeak;
  final Future<void> Function(String text) onCopy;
  final VoidCallback? onReport;
  final Future<void> Function(FileSeg f) onDownload;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final key = 'm$index';
    final speaking = speakingKey == key;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        constraints: BoxConstraints(maxWidth: math.min(680, MediaQuery.of(context).size.width * 0.92)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < msg.segments.length; i++)
            switch (msg.segments[i]) {
              TextSeg(:final text) => Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: ShapeDecoration(color: k.botBubble, shape: smooth(26)),
                  child: _LinkText(text, style: TextStyle(fontSize: 16, height: 1.4, color: msg.system ? k.muted : null)),
                ),
              final CodeSeg c => _CodeBlock(
                  seg: c,
                  speaking: speakingKey == '$key-c$i',
                  onSpeak: () => onSpeak('$key-c$i', c.code),
                  onCopy: () => onCopy(c.code),
                ),
              final FileSeg f => _FileCard(
                  seg: f,
                  onDownload: () => onDownload(f),
                  onOpen: () => openFilePreview(context, f, onDownload),
                  onCopy: f.ext == 'pdf' ? null : () => onCopy(f.content),
                ),
              ImageSeg(:final path) => _ImageCard(path: path),
              final DocSeg d => _DocCard(seg: d),
              ConfirmSeg(:final id) => ConfirmCard(key: ValueKey('cf-$id'), id: id),
            },
          if (!msg.system)
            Row(children: [
              _Action(
                icon: speaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
                tooltip: speaking ? tr('Стоп') : tr('Озвучить'),
                active: speaking,
                onTap: () => onSpeak(key, speakableText(msg.content)),
              ),
              _Action(icon: Icons.copy_rounded, tooltip: tr('Скопировать'), onTap: () => onCopy(stripImageMarkers(msg.content))),
              if (onReport != null) _Action(icon: Icons.flag_outlined, tooltip: tr('Пожаловаться'), onTap: onReport!),
            ]),
        ]),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.tooltip, required this.onTap, this.active = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => IconButton(
        visualDensity: VisualDensity.compact,
        iconSize: 19,
        tooltip: tooltip,
        color: active ? kOrange : KColors.of(context).muted,
        icon: Icon(icon),
        onPressed: onTap,
      );
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.seg, required this.speaking, required this.onSpeak, required this.onCopy});
  final CodeSeg seg;
  final bool speaking;
  final VoidCallback onSpeak;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: ShapeDecoration(color: const Color(0xFF16161A), shape: smooth(18, side: const BorderSide(color: Colors.white10))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: const BoxDecoration(color: Color(0xFF232329), borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
          child: Row(children: [
            Text(seg.lang.isEmpty ? tr('текст') : seg.lang, style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              tooltip: speaking ? tr('Стоп') : tr('Озвучить этот блок'),
              color: speaking ? kOrange : Colors.white60,
              icon: Icon(speaking ? Icons.stop_circle_outlined : Icons.play_circle_outline),
              onPressed: onSpeak,
            ),
            TextButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy_rounded, size: 15, color: Colors.white70),
              label: Text(tr('Копировать'), style: TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          ]),
        ),
        // код всегда слева направо, даже в арабском интерфейсе — иначе прокрутка стартует справа и режет начало строк
        Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(seg.code, textAlign: TextAlign.left, style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5, color: Color(0xFFEDEDED), height: 1.4)),
          ),
        ),
      ]),
    );
  }
}

/// Текст с кликабельными ссылками (источники поиска и т.п.)
class _LinkText extends StatefulWidget {
  const _LinkText(this.text, {this.style});
  final String text;
  final TextStyle? style;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pieces = splitLinks(widget.text);
    if (pieces.every((p) => p.url == null)) return SelectableText(widget.text, style: widget.style);
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    final linkStyle = TextStyle(color: kAccent, decoration: TextDecoration.underline, decorationColor: kAccent.withValues(alpha: 0.6));
    return SelectableText.rich(
      TextSpan(style: widget.style, children: [
        for (final p in pieces)
          if (p.url == null)
            TextSpan(text: p.text)
          else
            TextSpan(
              text: p.text,
              style: linkStyle,
              recognizer: (TapGestureRecognizer()..onTap = () => _open(p.url!)).also(_taps.add),
            ),
      ]),
    );
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

extension _Also<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}

/// Картинка из приватного бакета: показываем по временной подписанной ссылке.
class _ImageCard extends StatefulWidget {
  const _ImageCard({required this.path});
  final String path;

  static final _urls = <String, (String, DateTime)>{};

  @override
  State<_ImageCard> createState() => _ImageCardState();
}

class _ImageCardState extends State<_ImageCard> {
  String? _url;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = _ImageCard._urls[widget.path];
    if (cached != null && cached.$2.isAfter(DateTime.now())) {
      setState(() => _url = cached.$1);
      return;
    }
    try {
      final u = await supa.storage.from('images').createSignedUrl(widget.path, 3600);
      _ImageCard._urls[widget.path] = (u, DateTime.now().add(const Duration(minutes: 50)));
      if (mounted) setState(() => _url = u);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _download() async {
    final u = _url;
    if (u == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw Exception();
      final ext = widget.path.split('.').last;
      final saved = await saveBytes('koresh-${DateTime.now().millisecondsSinceEpoch}', ext, r.bodyBytes,
          mime: ext == 'png' ? MimeType.png : MimeType.jpeg);
      if (saved == null || saved.isEmpty) return;
      messenger.showSnackBar(SnackBar(content: Text(tr('Картинка сохранена 👌'))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Не получилось сохранить'))));
    }
  }

  Future<void> _share() async {
    final u = _url;
    if (u == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw Exception();
      final ext = widget.path.split('.').last;
      await shareBytes('koresh-${DateTime.now().millisecondsSinceEpoch}.$ext', r.bodyBytes, ext == 'png' ? 'image/png' : 'image/jpeg');
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Не получилось отправить'))));
    }
  }

  void _open() {
    final u = _url;
    if (u == null) return;
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.pop(ctx),
        child: InteractiveViewer(maxScale: 5, child: Center(child: Image.network(u))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    Widget body;
    if (_failed) {
      body = SizedBox(height: 120, child: Center(child: Text(tr('Картинка недоступна'), style: TextStyle(color: k.muted))));
    } else if (_url == null) {
      body = const SizedBox(height: 260, child: Center(child: CircularProgressIndicator()));
    } else {
      body = GestureDetector(
        onTap: _open,
        child: Image.network(
          _url!,
          fit: BoxFit.cover,
          loadingBuilder: (_, child, p) => p == null ? child : const SizedBox(height: 260, child: Center(child: CircularProgressIndicator())),
          errorBuilder: (_, __, ___) => SizedBox(height: 120, child: Center(child: Text(tr('Картинка не загрузилась'), style: TextStyle(color: k.muted)))),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      constraints: const BoxConstraints(maxWidth: 420),
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(color: k.card, shape: smooth(22)),
      child: Stack(children: [
        body,
        if (_url != null)
          Positioned(
            right: 8,
            bottom: 8,
            child: Row(children: [
              IconButton.filled(
                tooltip: tr('Отправить'),
                style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                icon: const Icon(Icons.ios_share_rounded, size: 20),
                onPressed: _share,
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: tr('Сохранить'),
                style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                icon: const Icon(Icons.download_rounded, size: 20),
                onPressed: _download,
              ),
            ]),
          ),
      ]),
    );
  }
}

/// Офисный документ, собранный скиллом (Word/Excel/PowerPoint/PDF): скачать или отправить
class _DocCard extends StatefulWidget {
  const _DocCard({required this.seg});
  final DocSeg seg;

  @override
  State<_DocCard> createState() => _DocCardState();
}

class _DocCardState extends State<_DocCard> {
  bool _busy = false;

  static (String, IconData, List<Color>) _look(String ext) => switch (ext) {
        'docx' => ('Word', Icons.description_rounded, const [Color(0xFF2B6CEE), Color(0xFF5B9BFF)]),
        'xlsx' => ('Excel', Icons.grid_on_rounded, const [Color(0xFF1E8E4E), Color(0xFF4CC17E)]),
        'pptx' => ('PowerPoint', Icons.slideshow_rounded, const [Color(0xFFD24726), Color(0xFFFF8A5B)]),
        _ => ('PDF', Icons.picture_as_pdf_rounded, const [Color(0xFFD93025), Color(0xFFFF6B5E)]),
      };

  Future<Uint8List?> _bytes() async {
    final u = await supa.storage.from('outputs').createSignedUrl(widget.seg.path, 600);
    final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 60));
    return r.statusCode == 200 ? r.bodyBytes : null;
  }

  Future<void> _run(bool share) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final b = await _bytes();
      if (b == null) throw Exception();
      final name = widget.seg.name;
      if (share) {
        await shareBytes(name, b, docMime(widget.seg.ext));
      } else {
        final base = name.substring(0, name.length - widget.seg.ext.length - 1);
        final saved = await saveBytes(base, widget.seg.ext, b, pdf: widget.seg.ext == 'pdf');
        if (saved != null && saved.isNotEmpty) messenger.showSnackBar(SnackBar(content: Text(kIsWeb ? tr('Скачал {0}', [name]) : tr('Сохранил {0} 👌', [name]))));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(share ? tr('Не получилось отправить') : tr('Не получилось сохранить'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final (label, icon, colors) = _look(widget.seg.ext);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(maxWidth: 460),
      decoration: ShapeDecoration(color: k.card, shape: smooth(20, side: BorderSide(color: colors.first.withValues(alpha: 0.45)))),
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.seg.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(tr('{0} · готов', [label]), style: TextStyle(color: k.muted, fontSize: 12)),
          ]),
        ),
        if (_busy)
          const Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
        else ...[
          IconButton(tooltip: tr('Отправить'), icon: const Icon(Icons.ios_share_rounded, size: 20), onPressed: () => _run(true)),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(44, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
            onPressed: () => _run(false),
            child: const Icon(Icons.download_rounded, size: 20),
          ),
        ],
      ]),
    );
  }
}

class _FileCard extends StatelessWidget {
  const _FileCard({required this.seg, required this.onDownload, required this.onOpen, this.onCopy});
  final FileSeg seg;
  final VoidCallback onDownload;
  final VoidCallback onOpen;
  final VoidCallback? onCopy;

  static IconData _icon(String ext) => switch (ext) {
        'pdf' => Icons.picture_as_pdf_outlined,
        'html' || 'htm' || 'css' || 'js' || 'ts' || 'php' || 'py' || 'dart' => Icons.code,
        'csv' || 'json' || 'xml' || 'sql' || 'yaml' || 'yml' => Icons.table_chart_outlined,
        _ => Icons.description_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final lines = '\n'.allMatches(seg.content).length + 1;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: ShapeDecoration(color: k.card, shape: smooth(20, side: BorderSide(color: kAccent.withValues(alpha: 0.35)))),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(gradient: LinearGradient(colors: [kAccent, kOrange]), borderRadius: BorderRadius.circular(12)),
          child: Icon(_icon(seg.ext), color: kOnAccent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen, // тап по названию — открыть файл прямо в Кореше
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(seg.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(tr('{0} · {1} стр. · нажми, чтобы открыть', [seg.ext.toUpperCase(), lines]), style: TextStyle(color: k.muted, fontSize: 12)),
          ]),
          ),
        ),
        IconButton(tooltip: tr('Открыть'), icon: const Icon(Icons.visibility_outlined, size: 20), onPressed: onOpen),
        if (onCopy != null) IconButton(tooltip: tr('Скопировать содержимое'), icon: const Icon(Icons.copy_rounded, size: 20), onPressed: onCopy),
        IconButton(
          tooltip: tr('Отправить'),
          icon: const Icon(Icons.ios_share_rounded, size: 20),
          onPressed: () => shareGeneratedFile(seg).catchError((_) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Не получилось отправить'))));
          }),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(44, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: onDownload,
          child: const Icon(Icons.download_rounded, size: 20),
        ),
      ]),
    );
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: ShapeDecoration(color: k.botBubble, shape: smooth(26)),
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: kAccent.withValues(alpha: 0.35 + 0.65 * (0.5 + 0.5 * math.sin((_c.value * 2 * math.pi) - i * 0.9))),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}


/// Кнопка голосового режима: стеклянный круг с «волной» звука в янтаре (вместо трубки).
/// Полоски тихо «дышат», чтобы было видно, что это живой голос.
class VoiceModeButton extends StatefulWidget {
  const VoiceModeButton({super.key, required this.onTap, this.tooltip});
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  State<VoiceModeButton> createState() => _VoiceModeButtonState();
}

class _VoiceModeButtonState extends State<VoiceModeButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat(reverse: true);
  static const _bars = [0.30, 0.55, 0.80, 1.0, 0.80, 0.55, 0.30];

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: widget.tooltip ?? '',
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: dark
                    ? [kAccentDeep.withValues(alpha: 0.45), const Color(0xFF17171C)]
                    : [kAccent.withValues(alpha: 0.25), Colors.white],
              ),
              border: Border.all(color: kAccent.withValues(alpha: 0.45), width: 1),
              boxShadow: [BoxShadow(color: kAccent.withValues(alpha: dark ? 0.22 : 0.15), blurRadius: 12)],
            ),
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < _bars.length; i++) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Container(
                    width: 2.6,
                    // Средние полоски качаются сильнее крайних, со сдвигом по фазе
                    height: 20 * _bars[i] * (0.82 + 0.18 * (i.isEven ? _c.value : 1 - _c.value)),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kAccent, kOrange]),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
