import 'package:flutter_test/flutter_test.dart';
import 'package:koresh/obd.dart';

void main() {
  test('CAN: 03 с байтом-количеством', () {
    expect(parseDtc('43 02 01 33 02 44\r\r', '03'), ['P0133', 'P0244']);
  });
  test('старый протокол: пары байтов, нули пропускаем', () {
    expect(parseDtc('43 01 33 00 00 00 00', '03'), ['P0133']);
  });
  test('нет ошибок', () {
    expect(parseDtc('43 00', '03'), isEmpty);
    expect(parseDtc('NO DATA', '03'), isEmpty);
  });
  test('буквы C/B/U', () {
    expect(parseDtc('43 03 41 23 81 11 C1 00', '03'), ['C0123', 'B0111', 'U0100']);
  });
  test('ожидающие (07 → 47)', () {
    expect(parseDtc('SEARCHING...\r47 01 03 00\r', '07'), ['P0300']);
  });
  test('датчики', () {
    expect(pidBytes('41 0C 1A F8', '0C'), [0x1A, 0xF8]);
    expect(kPids.firstWhere((p) => p.pid == '0C').calc([0x1A, 0xF8]), 1726);
    expect(kPids.firstWhere((p) => p.pid == '05').calc([0x7B]), 83);
    expect(pidBytes('NO DATA', '0D'), isNull);
  });
}
