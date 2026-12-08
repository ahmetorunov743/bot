import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Короткие звуки интерфейса: микрофон, отправка, звонок. Не забирают аудиофокус —
/// озвучка и запись не прерываются. Любая ошибка звука молча игнорируется.
class Sfx {
  Sfx._();
  static final Map<String, AudioPlayer> _players = {};
  static bool _ready = false;

  static Future<void> _init() async {
    if (_ready) return;
    _ready = true;
    if (!kIsWeb) {
      await AudioPlayer.global
          .setAudioContext(AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers).build())
          .catchError((_) {});
    }
  }

  /// Заранее грузим файлы, чтобы первый щелчок не опаздывал
  static Future<void> warmUp() async {
    try {
      await _init();
      for (final n in const ['mic_on', 'send', 'call_start', 'call_end', 'error']) {
        final p = _players[n] ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
        await p.setSource(AssetSource('sounds/$n.mp3'));
      }
    } catch (_) {}
  }

  static Future<void> _play(String n, [double volume = 0.7]) async {
    try {
      await _init();
      final p = _players[n] ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
      await p.stop();
      await p.play(AssetSource('sounds/$n.mp3'), volume: volume);
    } catch (_) {}
  }

  static Future<void> micOn() => _play('mic_on');
  static Future<void> send() => _play('send');
  static Future<void> callStart() => _play('call_start', 0.8);
  static Future<void> callEnd() => _play('call_end', 0.8);
  static Future<void> error() => _play('error', 0.6);
}
