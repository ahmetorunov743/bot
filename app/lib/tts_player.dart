// Проигрывание живой озвучки (PCM 16 бит моно от сервера).
// На сайте — через <audio> (WAV), на телефоне — через flutter_pcm_sound.
export 'tts_player_io.dart' if (dart.library.js_interop) 'tts_player_web.dart';
