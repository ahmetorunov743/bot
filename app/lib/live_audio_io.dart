import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

/// Телефон: держим свою очередь и подаём в динамик маленькими порциями (по 100 мс).
/// Так громкость можно менять почти мгновенно: приглушить, когда юзер заговорил,
/// и плавно увести в ноль, когда он перебил — без резкого обрыва.
class LiveAudio {
  static const rate = 24000;
  static const _block = 2400; // 100 мс
  final Queue<Int16List> _queue = Queue();
  int _offset = 0; // сколько уже взяли из первого куска
  bool _ready = false;
  bool _starving = true;
  bool _fading = false;
  double _gain = 0;
  double _target = 1;
  void Function()? onIdle;
  void Function()? onStart;

  Future<void> init() async {
    await FlutterPcmSound.setup(sampleRate: rate, channelCount: 1, iosAudioCategory: IosAudioCategory.playAndRecord);
    FlutterPcmSound.setFeedThreshold(_block);
    FlutterPcmSound.setFeedCallback(_onFeed);
    _ready = true;
  }

  bool get hasAudio => _queue.isNotEmpty || !_starving;

  void push(Uint8List bytes) {
    if (!_ready || bytes.length < 2) return;
    if (_fading) return; // старый ответ гасим — новые куски пойдут после
    final copy = Uint8List.fromList(bytes);
    _queue.add(copy.buffer.asInt16List(0, copy.length ~/ 2));
    if (_starving) {
      _starving = false;
      onStart?.call();
      // запас в 300 мс, чтобы звук не заикался, пока ждём следующий колбэк
      _feedNext();
      _feedNext();
      _feedNext();
    }
  }

  /// Юзер начал говорить поверх — приглушаем, но не обрываем
  void duck(bool on) {
    if (_fading) return;
    _target = on ? 0.3 : 1;
  }

  /// Перебили: плавно в ноль (~300 мс), остаток ответа выкидываем
  void fadeOut() {
    if (_starving && _queue.isEmpty) return;
    _fading = true;
    _target = 0;
  }

  void _onFeed(int remaining) {
    if (!_ready) return;
    if (_queue.isEmpty) {
      // Очередь пуста — ответ доигрывает последние ~100 мс. Не ждём remaining == 0: на части телефонов
      // этот колбэк больше не приходит, и приложение считало, что бот «всё ещё говорит» (глушило микрофон).
      if (!_starving) {
        _starving = true;
        _fading = false;
        _gain = 0;
        _target = 1;
        onIdle?.call();
      }
      return;
    }
    _feedNext();
  }

  void _feedNext() {
    final out = Int16List(_block);
    var n = 0;
    while (n < _block && _queue.isNotEmpty) {
      final head = _queue.first;
      final take = math.min(_block - n, head.length - _offset);
      out.setRange(n, n + take, head, _offset);
      n += take;
      _offset += take;
      if (_offset >= head.length) {
        _queue.removeFirst();
        _offset = 0;
      }
    }
    // Плавная громкость: вверх за ~40 мс (без щелчка), вниз за ~300 мс
    const up = 1 / (rate * 0.04);
    const down = 1 / (rate * 0.3);
    for (var i = 0; i < n; i++) {
      if (_gain < _target) {
        _gain = math.min(_target, _gain + up);
      } else if (_gain > _target) {
        _gain = math.max(_target, _gain - down);
      }
      out[i] = (out[i] * _gain).round();
    }
    if (_fading && _gain <= 0.001) {
      _queue.clear();
      _offset = 0;
    }
    if (n == 0) return;
    // ВАЖНО: sublistView считает в элементах Int16List (сэмплах), не в байтах
    FlutterPcmSound.feed(PcmArrayInt16(bytes: ByteData.sublistView(out, 0, n))).catchError((_) {});
  }

  Future<void> dispose() async {
    _ready = false;
    _queue.clear();
    FlutterPcmSound.setFeedCallback(null);
    try {
      await FlutterPcmSound.release();
    } catch (_) {}
  }
}
