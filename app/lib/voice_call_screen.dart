import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:record/record.dart' hide IosAudioCategory;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'glass.dart';
import 'live_audio.dart';
import 'main.dart';
import 'sfx.dart';
import 'theme.dart';
import 'visuals.dart';
import 'i18n.dart';

/// Голосовой звонок корешу через Gemini Live.
/// Ключ Gemini на телефон не попадает: сервер (voice-token) выдаёт одноразовый
/// токен, в котором уже зашиты модель, голос и характер кореша.
/// Возвращает id диалога, куда сохранилась расшифровка (или null).
class VoiceCallScreen extends StatefulWidget {
  const VoiceCallScreen({super.key, this.conversationId});
  final String? conversationId;

  @override
  State<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

enum _Phase { connecting, listening, speaking, ended }

class _Turn {
  _Turn(this.role);
  final String role; // user | assistant
  final StringBuffer text = StringBuffer();
}

class _VoiceCallScreenState extends State<VoiceCallScreen> with SingleTickerProviderStateMixin {
  static const _wsBase =
      'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained';
  static const _maxCall = Duration(minutes: 9, seconds: 30); // соединение Live живёт ~10 минут

  /// Насколько громко надо сказать, чтобы перебить Kimaro (эхо из динамика обычно тише)
  static const _bargeIn = 0.22;
  final _recorder = AudioRecorder();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat(reverse: true);

  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;
  StreamSubscription<Uint8List>? _micSub;
  Timer? _ticker;

  _Phase _phase = _Phase.connecting;
  String _status = tr('Дозваниваюсь до кореша…');
  String? _error;
  bool _muted = false;
  bool _closing = false;
  bool _endPending = false; // кореш попрощался по команде «отключайся»
  DateTime _lastAudioAt = DateTime(2000);
  Timer? _endTimer;
  LiveAudio _audio = LiveAudio();
  DateTime _lastLoud = DateTime(2000);
  bool _ducked = false;
  double _level = 0; // громкость микрофона для анимации
  final _started = DateTime.now();
  Duration _elapsed = Duration.zero;

  String? _callId;
  String? _convId;
  final List<_Turn> _turns = [];
  int _savedUpTo = 0; // реплики до этого номера уже сохранены (при смене голоса звонок переподключается)
  final _scroll = ScrollController();

  // Голос звонка: выбирается прямо здесь, сохраняется в профиле
  String _voice = 'm_low';
  bool _switching = false;
  bool _audioReady = false;
  static List<(String, String)> get _voices => [
        ('m_low', tr('Мужской низкий')),
        ('m_high', tr('Мужской высокий')),
        ('f_low', tr('Женский низкий')),
        ('f_high', tr('Женский высокий')),
      ];

  @override
  void initState() {
    super.initState();
    _convId = widget.conversationId;
    _loadVoice();
    _start();
  }

  Future<void> _loadVoice() async {
    try {
      final uid = supa.auth.currentUser?.id;
      if (uid == null) return;
      final p = await supa.from('profiles').select('voice').eq('id', uid).maybeSingle();
      final v = p?['voice'] as String?;
      if (v != null && mounted) setState(() => _voice = v);
    } catch (_) {}
  }

  /// Смена голоса: голос зашит в токен звонка, поэтому сохраняем разговор и переподключаемся
  Future<void> _pickVoice() async {
    if (_phase == _Phase.connecting || _phase == _Phase.ended || _switching) return;
    final v = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(tr('Голос Kimaro'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          for (final (key, label) in _voices)
            ListTile(
              onTap: () => Navigator.of(ctx).pop(key),
              leading: Icon(key.startsWith('f_') ? Icons.woman_outlined : Icons.man_outlined, color: key == _voice ? kAccent : null),
              title: Text(label, style: const TextStyle(fontSize: 16.5)),
              trailing: key == _voice ? Icon(Icons.check, color: kAccent) : null,
            ),
        ]),
      ),
    );
    if (v == null || v == _voice || !mounted || _closing) return;
    final old = _voice;
    setState(() {
      _voice = v;
      _switching = true;
      _phase = _Phase.connecting;
      _status = tr('Меняю голос…');
    });
    try {
      await supa.from('profiles').update({'voice': v}).eq('id', supa.auth.currentUser!.id);
    } catch (_) {
      if (mounted) setState(() => _voice = old);
    }
    // Тихо закрываем текущее соединение (без «звонок завершён»)
    _ticker?.cancel();
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _recorder.stop();
    } catch (_) {}
    await _audio.dispose();
    await _wsSub?.cancel();
    try {
      await _ws?.sink.close();
    } catch (_) {}
    await _saveTranscript();
    if (!mounted || _closing) return;
    _callId = null;
    _audio = LiveAudio();
    _audioReady = false;
    _switching = false;
    await _start();
  }

  // ---------- старт звонка ----------

  Future<void> _start() async {
    // Микрофон, токен у сервера и динамик готовим одновременно — голос включается быстрее
    final tokenF = supa.functions
        .invoke('voice-token', body: {'action': 'token', 'conversation_id': _convId, 'lang': appLang.value})
        .timeout(const Duration(seconds: 25));
    final audioF = _audio.init().then((_) => _audioReady = true).catchError((_) {});
    // 1. Микрофон
    bool allowed = false;
    try {
      allowed = await _recorder.hasPermission();
    } catch (_) {}
    if (!allowed) {
      tokenF.ignore();
      return _fail(
        kIsWeb
            ? tr('Нет доступа к микрофону 🎙️\nРазреши микрофон для сайта: значок замка слева от адреса → Микрофон.')
            : tr('Нет доступа к микрофону 🎙️\nРазреши его: Настройки телефона → Приложения → Кореш с района → Разрешения → Микрофон.'),
      );
    }

    // 2. Токен у нашего сервера (тут же проверяются лимиты)
    Map<String, dynamic> t;
    try {
      final res = await tokenF;
      t = (res.data as Map).cast<String, dynamic>();
    } on FunctionException catch (e) {
      final d = e.details;
      return _fail(serverError(d, tr('Сервер не дал позвонить. Попробуй позже.')));
    } catch (_) {
      return _fail(tr('Нет связи с сервером 😕 Проверь интернет.'));
    }
    await audioF;
    if (!mounted || _closing) return;
    _callId = t['call_id'] as String?;
    _convId = (t['conversation_id'] as String?) ?? _convId;

    // 3. WebSocket напрямую к Gemini Live с одноразовым токеном
    try {
      final uri = Uri.parse('$_wsBase?access_token=${Uri.encodeQueryComponent(t['token'] as String)}');
      final ws = WebSocketChannel.connect(uri);
      _ws = ws;
      await ws.ready.timeout(const Duration(seconds: 15));
      _wsSub = ws.stream.listen(_onServer, onDone: _onWsClosed, onError: (_) => _onWsClosed());
      // Конфиг (модель, голос, промпт) уже зашит в токен — сервер Google берёт его оттуда
      ws.sink.add(
        jsonEncode({
          'setup': {'model': 'models/${t['model']}'},
        }),
      );
    } catch (_) {
      return _fail(tr('Не получилось соединиться с голосом 😕 Проверь интернет и попробуй ещё раз.'));
    }

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed = DateTime.now().difference(_started));
      if (_elapsed >= _maxCall) _hangUp(reason: tr('Время звонка вышло, брат. Набери ещё раз, если надо.'));
    });
  }

  Future<void> _startAudio() async {
    // Плеер ответа: 24 кГц, 16 бит, моно, с плавной громкостью
    _audio.onStart = () {
      if (mounted && !_closing) {
        setState(() {
          _phase = _Phase.speaking;
          _status = tr('Кореш говорит…');
        });
      }
    };
    _audio.onIdle = () {
      _ducked = false;
      if (mounted && !_closing) {
        setState(() {
          _phase = _Phase.listening;
          _status = tr('Слушаю тебя…');
        });
      }
    };
    if (!_audioReady) await _audio.init(); // обычно уже готов — включали вместе с токеном

    // Микрофон: 16 кГц PCM16 моно, с шумо- и эхоподавлением (иначе кореш слышит сам себя)
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
          audioManagerMode: AudioManagerMode.modeInCommunication,
          speakerphone: true,
        ),
      ),
    );
    _micSub = stream.listen(_onMic);
    // Кореш первым не начинает: ждёт, пока заговоришь ты
  }

  // ---------- аудио ----------

  void _onMic(Uint8List chunk) {
    if (_muted || _closing || _endPending || chunk.isEmpty) return;
    // Уровень громкости (для анимации и чтобы отличить голос от эха)
    final bd = ByteData.sublistView(chunk);
    var peak = 0;
    for (var i = 0; i + 1 < chunk.length; i += 32) {
      peak = math.max(peak, bd.getInt16(i, Endian.little).abs());
    }
    final lvl = (peak / 32768).clamp(0.0, 1.0);
    // Пока Kimaro говорит, микрофон слышит его же голос из динамика (эхоподавление на громкой связи
    // не идеальное) — и модель перебивала сама себя. Тихое шлём как тишину, громкое (юзер перебивает) — как есть.
    final botTalking = _phase == _Phase.speaking || _audio.hasAudio;
    final out = botTalking && lvl < _bargeIn ? Uint8List(chunk.length) : chunk;
    _send({
      'realtimeInput': {
        'audio': {'data': base64Encode(out), 'mimeType': 'audio/pcm;rate=16000'},
      },
    });
    if (mounted && (lvl - _level).abs() > 0.05) setState(() => _level = lvl);
    // Заговорил поверх кореша — сразу приглушаем его (не обрываем); если это был шум — возвращаем громкость
    final now = DateTime.now();
    if (lvl > 0.14) _lastLoud = now;
    if (_phase == _Phase.speaking) {
      if (!_ducked && lvl > 0.14) {
        _ducked = true;
        _audio.duck(true);
      } else if (_ducked && now.difference(_lastLoud) > const Duration(milliseconds: 900)) {
        _ducked = false;
        _audio.duck(false);
      }
    }
  }

  void _playChunk(String b64) {
    if (_closing) return;
    _lastAudioAt = DateTime.now();
    _audio.push(base64Decode(b64));
  }

  /// Перебили (barge-in): плавно уводим голос в ноль за ~0.3 с и слушаем
  void _stopPlayback() {
    _audio.fadeOut();
    if (mounted) {
      setState(() {
        _phase = _Phase.listening;
        _status = tr('Слушаю тебя…');
      });
    }
  }

  // ---------- протокол Live ----------

  void _send(Map<String, dynamic> msg) {
    if (_closing) return;
    try {
      _ws?.sink.add(jsonEncode(msg));
    } catch (_) {}
  }

  void _onServer(dynamic raw) {
    Map<String, dynamic> m;
    try {
      final s = raw is String ? raw : utf8.decode(raw as List<int>);
      m = (jsonDecode(s) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }

    if (m.containsKey('setupComplete')) {
      setState(() {
        _phase = _Phase.listening;
        _status = tr('На связи. Говори!');
      });
      _startAudio().catchError((_) => _fail(tr('Не смог включить микрофон или динамик.')));
      return;
    }
    if (m.containsKey('goAway')) {
      _hangUp(reason: tr('Связь скоро оборвётся — звонок завершён. Набери ещё раз.'));
      return;
    }
    final tc = m['toolCall'];
    if (tc is Map && tc['functionCalls'] is List) {
      _onToolCalls(tc['functionCalls'] as List);
      return;
    }
    final sc = m['serverContent'];
    if (sc is! Map) return;

    if (sc['interrupted'] == true) _stopPlayback();

    final parts = (sc['modelTurn'] is Map ? sc['modelTurn']['parts'] : null) as List?;
    for (final p in parts ?? const []) {
      final data = p is Map && p['inlineData'] is Map ? p['inlineData']['data'] : null;
      if (data is String) _playChunk(data);
    }
    final inText = sc['inputTranscription'] is Map ? sc['inputTranscription']['text'] : null;
    if (inText is String && inText.isNotEmpty) _addTranscript('user', inText);
    final outText = sc['outputTranscription'] is Map ? sc['outputTranscription']['text'] : null;
    if (outText is String && outText.isNotEmpty) _addTranscript('assistant', outText);
  }

  /// Модель просит закончить звонок: отвечаем ей и вешаем трубку, когда договорит прощание
  void _onToolCalls(List calls) {
    final responses = <Map<String, dynamic>>[];
    var end = false;
    for (final c in calls) {
      if (c is! Map) continue;
      final name = c['name'];
      responses.add({
        if (c['id'] != null) 'id': c['id'],
        'name': name,
        'response': {'result': name == 'end_call' ? 'ok' : 'unknown tool'},
      });
      if (name == 'end_call') end = true;
    }
    if (responses.isNotEmpty)
      _send({
        'toolResponse': {'functionResponses': responses},
      });
    if (end && !_endPending) {
      _endPending = true;
      final since = DateTime.now();
      if (mounted) setState(() => _status = tr('Кореш прощается…'));
      _endTimer = Timer.periodic(const Duration(milliseconds: 300), (t) {
        final now = DateTime.now();
        final quiet = now.difference(_lastAudioAt) > const Duration(milliseconds: 1200) && _phase != _Phase.speaking;
        if ((quiet && now.difference(since) > const Duration(milliseconds: 1500)) || now.difference(since) > const Duration(seconds: 9)) {
          t.cancel();
          _hangUp();
        }
      });
    }
  }

  void _addTranscript(String role, String piece) {
    if (_turns.length <= _savedUpTo || _turns.last.role != role) _turns.add(_Turn(role));
    _turns.last.text.write(piece);
    // Живой текст разговора на экране: прокручиваем к последней реплике
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  void _onWsClosed() {
    if (_closing || _switching) return;
    final code = _ws?.closeCode;
    final reason = (_ws?.closeReason ?? '').toLowerCase();
    if (_phase == _Phase.connecting && (reason.contains('token') || reason.contains('expire') || reason.contains('auth') || code == 1008)) {
      _hangUp(reason: tr('Токен звонка истёк или уже использован. Нажми «Позвонить» ещё раз.'));
    } else if (reason.contains('quota') || reason.contains('resource')) {
      _hangUp(reason: tr('Бесплатные голосовые мозги сейчас перегружены 😵 Попробуй позже.'));
    } else {
      _hangUp(reason: tr('Связь оборвалась 📵 Проверь интернет и набери ещё раз.'));
    }
  }

  // ---------- завершение ----------

  void _fail(String msg) => _hangUp(reason: msg);

  Future<void> _hangUp({String? reason}) async {
    if (_closing) return;
    _closing = true;
    _ticker?.cancel();
    _endTimer?.cancel();
    if (mounted) {
      setState(() {
        _phase = _Phase.ended;
        _error = reason;
        _status = reason == null ? tr('Сохраняю разговор…') : tr('Звонок завершён');
      });
    }
    await _micSub?.cancel();
    try {
      await _recorder.stop();
    } catch (_) {}
    await _audio.dispose();
    Sfx.callEnd();
    await _wsSub?.cancel();
    try {
      await _ws?.sink.close();
    } catch (_) {}

    await _saveTranscript();
    if (reason == null && mounted) Navigator.of(context).pop(_convId);
  }

  Future<void> _saveTranscript() async {
    final turns = _turns
        .skip(_savedUpTo)
        .map((t) => {'role': t.role, 'text': t.text.toString().trim()})
        .where((t) => (t['text'] as String).isNotEmpty)
        .toList();
    if (_callId == null) return; // сохраняем даже пустой звонок: сервер так считает его длительность
    try {
      final res = await supa.functions
          .invoke('voice-token', body: {'action': 'save', 'call_id': _callId, 'conversation_id': _convId, 'turns': turns})
          .timeout(const Duration(seconds: 20));
      final id = (res.data as Map?)?['conversation_id'];
      if (id is String) _convId = id;
      _savedUpTo = _turns.length;
    } catch (_) {
      if (mounted && _error == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Расшифровку звонка сохранить не вышло'))));
      }
    }
  }

  @override
  void dispose() {
    if (!_closing) {
      _closing = true;
      _micSub?.cancel();
      _recorder.stop().catchError((_) => null);
      _audio.dispose();
      _wsSub?.cancel();
      _ws?.sink.close();
      _ticker?.cancel();
      _endTimer?.cancel();
    }
    _recorder.dispose();
    _pulse.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ---------- UI ----------

  String get _time {
    final m = _elapsed.inMinutes.toString().padLeft(2, '0');
    final s = (_elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final speaking = _phase == _Phase.speaking;
    final ended = _phase == _Phase.ended;
    return PopScope(
      canPop: ended,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _hangUp();
      },
      child: Scaffold(
        backgroundColor: kBgDark,
        body: Stack(
          children: [
            // Северное сияние: когда Кореш говорит — разгорается, когда слушает — тлеет
            Positioned.fill(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: ended ? 0.0 : (speaking ? 1.0 : (_phase == _Phase.connecting ? 0.25 : 0.3 + _level * 0.8))),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOut,
                builder: (_, v, __) => v < 0.01 ? const SizedBox.shrink() : Theme(data: ThemeData(brightness: Brightness.dark), child: Aurora(intensity: v)),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                child: Column(
                  children: [
                    const Text('Kimaro', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(ended ? tr('звонок завершён') : _time, style: const TextStyle(color: Colors.white54)),
                    const SizedBox(height: 12),
                    // Выбор голоса прямо в звонке
                    if (!ended)
                      GestureDetector(
                        onTap: _pickVoice,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: ShapeDecoration(
                            color: const Color(0x14FFFFFF),
                            shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.graphic_eq, size: 16, color: kAccent),
                            const SizedBox(width: 8),
                            Text(
                              _voices.firstWhere((v) => v.$1 == _voice, orElse: () => _voices.first).$2,
                              style: const TextStyle(fontSize: 14, color: Colors.white),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.expand_more, size: 18, color: Colors.white54),
                          ]),
                        ),
                      ),
                    const SizedBox(height: 18),
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, __) {
                        final orb = _turns.any((t) => t.text.isNotEmpty) ? 104.0 : 150.0;
                        final base = ended ? 0.0 : (speaking ? 0.18 : 0.06 + _level * 0.5);
                        final scale = 1 + base * (0.6 + 0.4 * _pulse.value);
                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            Transform.scale(
                              scale: scale * 1.3,
                              child: Container(
                                width: orb + 10,
                                height: orb + 10,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: RadialGradient(
                                    colors: [
                                      kAccent.withValues(alpha: ended ? 0.04 : (speaking ? 0.35 : 0.16)),
                                      kAccent.withValues(alpha: 0),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Transform.scale(
                              scale: scale,
                              child: KoreshOrb(size: orb, bg: kBgDark),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    Text(
                      _error ?? _status,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, color: _error != null ? kDanger : Colors.white70),
                    ),
                    if (_phase == _Phase.connecting) ...[
                      const SizedBox(height: 12),
                      const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                    ],
                    const SizedBox(height: 12),
                    // Живой текст: что говоришь ты и что отвечает Kimaro (как субтитры)
                    Expanded(
                      child: ShaderMask(
                        shaderCallback: (r) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black, Colors.black],
                          stops: [0, 0.12, 1],
                        ).createShader(r),
                        blendMode: BlendMode.dstIn,
                        child: ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.only(top: 16, bottom: 8),
                          itemCount: _turns.length,
                          itemBuilder: (_, i) {
                            final t = _turns[i];
                            final text = t.text.toString().trim();
                            if (text.isEmpty) return const SizedBox.shrink();
                            final me = t.role == 'user';
                            return Align(
                              alignment: me ? Alignment.centerRight : Alignment.centerLeft,
                              child: Container(
                                constraints: const BoxConstraints(maxWidth: 320),
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                decoration: ShapeDecoration(
                                  color: me ? kAccentDeep.withValues(alpha: 0.55) : const Color(0x14FFFFFF),
                                  shape: smooth(22),
                                ),
                                child: Text(text, style: TextStyle(fontSize: 15, height: 1.35, color: me ? kTextMain : Colors.white.withValues(alpha: 0.92))),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!ended)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _RoundButton(
                            icon: _muted ? Icons.mic_off : Icons.mic,
                            label: _muted ? tr('Включить') : tr('Замьютить'),
                            color: _muted ? Colors.white : Colors.white24,
                            iconColor: _muted ? Colors.black : Colors.white,
                            onTap: () {
                              setState(() => _muted = !_muted);
                              // Сообщаем, что поток с микрофона на паузе, чтобы кореш не ждал продолжения
                              if (_muted)
                                _send({
                                  'realtimeInput': {'audioStreamEnd': true},
                                });
                            },
                          ),
                          _RoundButton(
                            icon: Icons.call_end,
                            label: tr('Завершить'),
                            color: kDanger,
                            iconColor: Colors.white,
                            onTap: () => _hangUp(),
                          ),
                        ],
                      )
                    else
                      FilledButton(onPressed: () => Navigator.of(context).pop(_convId), child: Text(tr('Вернуться в чат'))),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.color, required this.iconColor, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 72, height: 72, child: Icon(icon, color: iconColor, size: 32)),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70)),
      ],
    );
  }
}
