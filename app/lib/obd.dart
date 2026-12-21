// Этап 6.5: OBD2 через адаптер ELM327 (Android, Bluetooth). Разбор ответов — чистые функции (есть тесты).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Текст, который экран диагностики передаёт в чат («Разобрать с Kimaro»)
final chatDraft = ValueNotifier<String?>(null);

const _ch = MethodChannel('kimaro/obd');

/// Только hex-цифры из ответа (без пробелов, «SEARCHING...», эха и т. п.)
List<String> hexLines(String raw) => raw
    .replaceAll('\r', '\n')
    .split('\n')
    .map((l) => l.trim().toUpperCase().replaceAll(' ', ''))
    .where((l) => l.isNotEmpty && RegExp(r'^[0-9A-F]+$').hasMatch(l))
    .toList();

String _code(int a, int b) {
  const letters = ['P', 'C', 'B', 'U'];
  final l = letters[(a >> 6) & 3];
  final d1 = (a >> 4) & 3;
  final rest = ((a & 0xF) << 8 | b).toRadixString(16).toUpperCase().padLeft(3, '0');
  return '$l$d1$rest';
}

/// Коды ошибок из ответа на 03/07/0A (ответ начинается с 43/47/4A).
/// CAN: после 43 идёт байт-количество; старые протоколы: сразу пары байтов.
List<String> parseDtc(String raw, String mode) {
  final head = (int.parse(mode, radix: 16) + 0x40).toRadixString(16).toUpperCase();
  final codes = <String>{};
  for (var l in hexLines(raw)) {
    // с заголовками ATH1 бывает «7E8 06 43 ...» — ищем начало ответа
    final i = l.indexOf(head);
    if (i < 0 || i.isOdd) continue;
    var data = l.substring(i + 2);
    final bytes = <int>[for (var k = 0; k + 1 < data.length; k += 2) int.parse(data.substring(k, k + 2), radix: 16)];
    var start = 0;
    if (bytes.length.isOdd) start = 1; // CAN: первый байт — сколько кодов
    for (var k = start; k + 1 < bytes.length; k += 2) {
      if (bytes[k] == 0 && bytes[k + 1] == 0) continue;
      codes.add(_code(bytes[k], bytes[k + 1]));
    }
  }
  return codes.toList();
}

/// Байты данных ответа режима 01 на PID (после «41 PID»)
List<int>? pidBytes(String raw, String pid) {
  final want = '41${pid.toUpperCase()}';
  for (final l in hexLines(raw)) {
    final i = l.indexOf(want);
    if (i < 0) continue;
    final d = l.substring(i + 4);
    return [for (var k = 0; k + 1 < d.length; k += 2) int.parse(d.substring(k, k + 2), radix: 16)];
  }
  return null;
}

class Pid {
  const Pid(this.pid, this.name, this.unit, this.calc);
  final String pid, name, unit;
  final double Function(List<int> b) calc;
}

/// Основные датчики (стандарт SAE J1979)
final kPids = <Pid>[
  Pid('0C', 'Обороты', 'об/мин', (b) => (b[0] * 256 + b[1]) / 4),
  Pid('0D', 'Скорость', 'км/ч', (b) => b[0].toDouble()),
  Pid('05', 'Температура ОЖ', '°C', (b) => b[0] - 40.0),
  Pid('04', 'Нагрузка двигателя', '%', (b) => b[0] * 100 / 255),
  Pid('11', 'Дроссель', '%', (b) => b[0] * 100 / 255),
  Pid('0F', 'Температура впуска', '°C', (b) => b[0] - 40.0),
  Pid('0B', 'Давление во впуске', 'кПа', (b) => b[0].toDouble()),
  Pid('2F', 'Уровень топлива', '%', (b) => b[0] * 100 / 255),
  Pid('42', 'Напряжение блока', 'В', (b) => (b[0] * 256 + b[1]) / 1000),
];

class ObdError implements Exception {
  ObdError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Obd {
  static Future<bool> permission() async => await _ch.invokeMethod<bool>('permission') ?? false;

  static Future<List<({String name, String address})>> devices() async {
    try {
      final l = await _ch.invokeListMethod<Map>('devices') ?? [];
      return [for (final d in l) (name: '${d['name']}', address: '${d['address']}')];
    } on PlatformException catch (e) {
      throw ObdError(e.message ?? e.code);
    }
  }

  static Future<String> send(String cmd, {int timeout = 3000}) async {
    try {
      return await _ch.invokeMethod<String>('send', {'cmd': cmd, 'timeout': timeout}) ?? '';
    } on PlatformException catch (e) {
      throw ObdError(e.message ?? e.code);
    }
  }

  /// Подключение и настройка адаптера. Возвращает версию ELM.
  static Future<String> connect(String address) async {
    try {
      await _ch.invokeMethod('connect', {'address': address});
    } on PlatformException catch (e) {
      throw ObdError(e.message ?? e.code);
    }
    final id = await send('ATZ', timeout: 4000);
    for (final c in ['ATE0', 'ATL0', 'ATS0', 'ATH0', 'ATSP0']) {
      await send(c);
    }
    // первая команда к машине — тут адаптер ищет протокол
    final r = await send('0100', timeout: 10000);
    if (r.toUpperCase().contains('UNABLE') || r.toUpperCase().contains('NO DATA') || r.toUpperCase().contains('ERROR')) {
      throw ObdError('Адаптер на связи, но машина не отвечает. Включи зажигание (или заведи двигатель) и попробуй ещё раз.');
    }
    return RegExp(r'ELM327\s*v?[\d.]+', caseSensitive: false).firstMatch(id)?.group(0) ?? 'ELM327';
  }

  static Future<void> disconnect() async {
    try {
      await _ch.invokeMethod('disconnect');
    } catch (_) {}
  }

  static Future<({List<String> stored, List<String> pending, List<String> permanent})> readCodes() async {
    final s = parseDtc(await send('03', timeout: 6000), '03');
    final p = parseDtc(await send('07', timeout: 6000), '07');
    List<String> perm = [];
    try {
      perm = parseDtc(await send('0A', timeout: 6000), '0A');
    } catch (_) {}
    return (stored: s, pending: p, permanent: perm);
  }

  /// Сброс ошибок (режим 04). Только по явному подтверждению пользователя.
  static Future<bool> clearCodes() async => hexLines(await send('04', timeout: 8000)).any((l) => l.contains('44'));

  static Future<String?> battery() async {
    final r = (await send('ATRV')).trim();
    return RegExp(r'^\d{1,2}\.\d\s*V$', caseSensitive: false).hasMatch(r) ? r.replaceAll(' ', '') : null;
  }

  static Future<Map<String, String>> live() async {
    final out = <String, String>{};
    for (final p in kPids) {
      try {
        final b = pidBytes(await send('01${p.pid}', timeout: 1500), p.pid);
        if (b == null || b.length < (p.pid == '0C' || p.pid == '42' ? 2 : 1)) continue;
        final v = p.calc(b);
        out[p.pid] = v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
      } on ObdError {
        rethrow;
      } catch (_) {}
    }
    return out;
  }
}
