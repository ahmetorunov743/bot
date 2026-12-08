import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

class PcmPlayer {
  Completer<void>? _done;
  int _rate = 0;

  /// Играет кусок и ждёт, пока он доиграет (или пока не нажмут «стоп»).
  Future<void> play(Uint8List pcm, int rate) async {
    await stop();
    if (_rate != rate) {
      await FlutterPcmSound.setup(sampleRate: rate, channelCount: 1);
      _rate = rate;
    }
    final done = _done = Completer<void>();
    FlutterPcmSound.setFeedThreshold(rate ~/ 10);
    FlutterPcmSound.setFeedCallback((remaining) {
      if (remaining == 0 && !done.isCompleted) done.complete();
    });
    await FlutterPcmSound.feed(PcmArrayInt16(bytes: ByteData.sublistView(pcm)));
    // страховка, если колбэк не придёт: длительность + запас
    final ms = pcm.length * 1000 ~/ (2 * rate) + 1500;
    await Future.any([done.future, Future.delayed(Duration(milliseconds: ms))]);
    if (!done.isCompleted) done.complete();
  }

  void warmUp() {}

  /// Играет звук по мере прихода из сети (поток PCM16 моно) и ждёт конца.
  Future<void> playStream(Stream<Uint8List> pcm, int rate) async {
    await stop();
    if (_rate != rate) {
      await FlutterPcmSound.setup(sampleRate: rate, channelCount: 1);
      _rate = rate;
    }
    final done = _done = Completer<void>();
    var ended = false;
    FlutterPcmSound.setFeedThreshold(rate ~/ 10);
    FlutterPcmSound.setFeedCallback((remaining) {
      if (remaining == 0 && ended && !done.isCompleted) done.complete();
    });
    var fed = 0;
    DateTime? start;
    await for (final b in pcm) {
      if (done.isCompleted) return;
      if (b.isEmpty) continue;
      start ??= DateTime.now();
      fed += b.length;
      await FlutterPcmSound.feed(PcmArrayInt16(bytes: ByteData.sublistView(b)));
    }
    ended = true;
    if (start == null || done.isCompleted) return;
    // страховка, если колбэк не придёт: сколько звука осталось доиграть + запас
    final left = fed * 1000 ~/ (2 * rate) - DateTime.now().difference(start).inMilliseconds + 1500;
    await Future.any([done.future, Future.delayed(Duration(milliseconds: left.clamp(300, 120000)))]);
    if (!done.isCompleted) done.complete();
  }

  Future<void> stop() async {
    final d = _done;
    _done = null;
    if (d != null && !d.isCompleted) {
      d.complete();
      await FlutterPcmSound.release();
      _rate = 0;
    }
  }

  Future<void> dispose() async {
    await stop();
    await FlutterPcmSound.release();
    _rate = 0;
  }
}
