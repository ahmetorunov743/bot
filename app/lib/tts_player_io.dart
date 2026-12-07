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
