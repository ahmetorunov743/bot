import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class PcmPlayer {
  web.HTMLAudioElement? _audio;
  String? _url;
  Completer<void>? _done;
  web.AudioContext? _ctx;
  List<web.AudioBufferSourceNode> _srcs = [];

  /// AudioContext создаём прямо в нажатии (иначе браузер не даст играть звук)
  void warmUp() {
    try {
      final c = _ctx ??= web.AudioContext();
      if (c.state == 'suspended') c.resume();
    } catch (_) {}
  }

  /// Потоковая озвучка: каждый кусок PCM ставим в очередь Web Audio сразу, как пришёл.
  Future<void> playStream(Stream<Uint8List> pcm, int rate) async {
    await stop();
    warmUp();
    final ctx = _ctx;
    if (ctx == null) return;
    final done = _done = Completer<void>();
    final srcs = _srcs = [];
    var t = 0.0;
    await for (final b in pcm) {
      if (done.isCompleted) return;
      final n = b.length ~/ 2;
      if (n == 0) continue;
      final bd = ByteData.sublistView(b);
      final f = Float32List(n);
      for (var i = 0; i < n; i++) {
        f[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
      }
      final buf = ctx.createBuffer(1, n, rate);
      buf.copyToChannel(f.toJS, 0);
      final src = ctx.createBufferSource()..buffer = buf;
      src.connect(ctx.destination);
      final now = ctx.currentTime;
      if (t < now + 0.02) t = now + 0.05; // сеть подтормозила — продолжаем без наложения
      src.start(t);
      t += n / rate;
      srcs.add(src);
    }
    if (done.isCompleted) return;
    final left = ((t - ctx.currentTime) * 1000).round() + 150;
    await Future.any([done.future, Future.delayed(Duration(milliseconds: left.clamp(0, 120000)))]);
    if (!done.isCompleted) done.complete();
  }

  Future<void> play(Uint8List pcm, int rate) async {
    await stop();
    final wav = _wav(pcm, rate);
    final blob = web.Blob([wav.toJS].toJS, web.BlobPropertyBag(type: 'audio/wav'));
    final url = _url = web.URL.createObjectURL(blob);
    final a = _audio = web.HTMLAudioElement()..src = url;
    final done = _done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    a.onended = ((web.Event _) => finish()).toJS;
    a.onerror = ((web.Event _) => finish()).toJS;
    try {
      await a.play().toDart;
    } catch (_) {
      finish();
    }
    await done.future;
    _cleanup(a, url);
  }

  void _cleanup(web.HTMLAudioElement a, String url) {
    a.pause();
    web.URL.revokeObjectURL(url);
    if (identical(_audio, a)) {
      _audio = null;
      _url = null;
    }
  }

  Future<void> stop() async {
    for (final s in _srcs) {
      try {
        s.stop();
      } catch (_) {}
    }
    _srcs = [];
    final d = _done, a = _audio, u = _url;
    _done = null;
    if (a != null && u != null) _cleanup(a, u);
    if (d != null && !d.isCompleted) d.complete();
  }

  Future<void> dispose() => stop();

  /// Заголовок WAV вокруг сырого PCM16 моно
  static Uint8List _wav(Uint8List pcm, int rate) {
    final h = ByteData(44);
    void str(int o, String s) {
      for (var i = 0; i < s.length; i++) {
        h.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    h.setUint32(4, 36 + pcm.length, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, 1, Endian.little); // моно
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, rate * 2, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    str(36, 'data');
    h.setUint32(40, pcm.length, Endian.little);
    return Uint8List(44 + pcm.length)
      ..setAll(0, h.buffer.asUint8List())
      ..setAll(44, pcm);
  }
}
