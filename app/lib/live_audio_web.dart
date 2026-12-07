import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Браузер: Web Audio. Каждый кусок ставим в расписание сразу за предыдущим,
/// а громкость крутим через GainNode — плавно приглушаем и гасим при перебивании.
class LiveAudio {
  static const rate = 24000;
  web.AudioContext? _ctx;
  web.GainNode? _gain;
  final List<web.AudioBufferSourceNode> _sources = [];
  double _next = 0;
  bool _fading = false;
  void Function()? onIdle;
  void Function()? onStart;

  Future<void> init() async {
    final ctx = web.AudioContext();
    _ctx = ctx;
    final g = ctx.createGain();
    g.connect(ctx.destination);
    _gain = g;
    if (ctx.state == 'suspended') await ctx.resume().toDart;
  }

  bool get hasAudio => _sources.isNotEmpty;

  void push(Uint8List bytes) {
    final ctx = _ctx, gain = _gain;
    if (ctx == null || gain == null || bytes.length < 2 || _fading) return;
    final copy = Uint8List.fromList(bytes);
    final pcm = copy.buffer.asInt16List(0, copy.length ~/ 2);
    final f = Float32List(pcm.length);
    for (var i = 0; i < pcm.length; i++) {
      f[i] = pcm[i] / 32768;
    }
    final buf = ctx.createBuffer(1, f.length, rate);
    buf.copyToChannel(f.toJS, 0);
    final src = ctx.createBufferSource();
    src.buffer = buf;
    src.connect(gain);
    final now = ctx.currentTime;
    if (_sources.isEmpty) {
      // Новый ответ: мягкий вход без щелчка
      _next = now + 0.05;
      gain.gain.cancelScheduledValues(now);
      gain.gain.setValueAtTime(0, now);
      gain.gain.linearRampToValueAtTime(1, now + 0.09);
      onStart?.call();
    }
    if (_next < now) _next = now + 0.02;
    src.start(_next);
    _next += buf.duration;
    _sources.add(src);
    src.onended = ((web.Event _) {
      _sources.remove(src);
      if (_sources.isEmpty) {
        _fading = false;
        onIdle?.call();
      }
    }).toJS;
  }

  void duck(bool on) {
    final ctx = _ctx, gain = _gain;
    if (ctx == null || gain == null || _fading || _sources.isEmpty) return;
    final now = ctx.currentTime;
    gain.gain.cancelScheduledValues(now);
    gain.gain.setValueAtTime(gain.gain.value, now);
    gain.gain.linearRampToValueAtTime(on ? 0.3 : 1, now + 0.2);
  }

  void fadeOut() {
    final ctx = _ctx, gain = _gain;
    if (ctx == null || gain == null || _sources.isEmpty) return;
    _fading = true;
    final now = ctx.currentTime;
    gain.gain.cancelScheduledValues(now);
    gain.gain.setValueAtTime(gain.gain.value, now);
    gain.gain.linearRampToValueAtTime(0, now + 0.3);
    for (final s in List.of(_sources)) {
      try {
        s.stop(now + 0.32);
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    for (final s in List.of(_sources)) {
      try {
        s.stop();
      } catch (_) {}
    }
    _sources.clear();
    try {
      await _ctx?.close().toDart;
    } catch (_) {}
    _ctx = null;
  }
}
