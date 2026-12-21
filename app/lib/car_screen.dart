// Этап 6.5: плагин «Диагностика машин» — режим автомеханика в чате + OBD2-сканер (Android, ELM327 по Bluetooth).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'i18n.dart';
import 'info_button.dart';
import 'main.dart';
import 'obd.dart';
import 'theme.dart';

class CarPluginTile extends StatefulWidget {
  const CarPluginTile({super.key, required this.pro});
  final bool pro;
  @override
  State<CarPluginTile> createState() => _CarPluginTileState();
}

class _CarPluginTileState extends State<CarPluginTile> {
  bool _on = false, _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supa.from('user_plugins').select('enabled').eq('user_id', supa.auth.currentUser!.id).eq('plugin', 'car').maybeSingle();
      if (mounted) setState(() => _on = r?['enabled'] == true);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggle(bool v) async {
    setState(() => _on = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': 'car', 'enabled': v});
    } catch (_) {
      if (mounted) {
        setState(() => _on = !v);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Не сохранилось'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        leading: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: const Color(0xFF34C759), borderRadius: BorderRadius.circular(7)),
          child: const Icon(Icons.directions_car_filled, size: 18, color: Colors.white),
        ),
        title: Row(children: [
          Flexible(child: Text(tr('Диагностика машин'))),
          InfoButton(tr('Диагностика машин'),
              tr('Kimaro становится автомехаником: разбирает коды ошибок, симптомы и фото приборной панели, говорит, можно ли ехать. На Android можно подключить Bluetooth-адаптер OBD2 (ELM327): прочитать и сбросить ошибки, смотреть датчики.'),
              size: 18),
        ]),
        subtitle: Text(_on ? tr('Включён') : tr('Выключен'), style: TextStyle(color: k.muted)),
        trailing: !widget.pro ? Icon(Icons.lock_outline, color: k.muted) : Switch(value: _on, onChanged: _loading ? null : _toggle),
      ),
      if (widget.pro)
        IosTile(
          icon: Icons.bluetooth_searching,
          color: const Color(0xFF34C759),
          title: tr('OBD2-сканер'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CarScreen())),
        ),
    ]);
  }
}

class CarScreen extends StatefulWidget {
  const CarScreen({super.key});
  @override
  State<CarScreen> createState() => _CarScreenState();
}

class _CarScreenState extends State<CarScreen> {
  List<({String name, String address})> _devices = [];
  String? _connected, _elm, _error, _battery;
  bool _busy = false, _liveOn = false;
  ({List<String> stored, List<String> pending, List<String> permanent})? _codes;
  Map<String, String> _live = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _loadDevices();
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_connected != null) Obd.disconnect();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on ObdError catch (e) {
      _error = e.message;
    } catch (e) {
      _error = tr('Что-то пошло не так');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _loadDevices() => _run(() async {
        if (!await Obd.permission()) throw ObdError(tr('Нужно разрешение «Устройства поблизости», чтобы подключиться к адаптеру.'));
        _devices = await Obd.devices();
      });

  Future<void> _connect(({String name, String address}) d) => _run(() async {
        _elm = await Obd.connect(d.address);
        _connected = d.name;
        _battery = await Obd.battery();
      });

  Future<void> _read() => _run(() async => _codes = await Obd.readCodes());

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Сбросить ошибки?')),
        content: Text(tr('Лампа «Check Engine» погаснет, а сохранённые данные об ошибках сотрутся. Если причина не устранена, ошибка вернётся. Не сбрасывай перед поездкой в сервис — мастеру эти данные нужны.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Сбросить'))),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      final done = await Obd.clearCodes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done ? tr('Ошибки сброшены') : tr('Машина не подтвердила сброс. Включи зажигание при заглушенном двигателе и попробуй ещё раз.'))));
      if (done) _codes = await Obd.readCodes();
    });
  }

  void _toggleLive() {
    if (_liveOn) {
      _timer?.cancel();
      setState(() => _liveOn = false);
      return;
    }
    setState(() => _liveOn = true);
    Future<void> tick() async {
      if (!_liveOn || !mounted) return;
      try {
        final v = await Obd.live();
        if (mounted) setState(() => _live = v);
      } on ObdError catch (e) {
        if (mounted) setState(() {
          _error = e.message;
          _liveOn = false;
        });
        return;
      }
      if (_liveOn && mounted) _timer = Timer(const Duration(milliseconds: 800), tick);
    }

    tick();
  }

  void _askKimaro() {
    final c = _codes;
    final b = StringBuffer(tr('Разбери диагностику моей машины.'));
    if (c != null) {
      b.write('\n${tr('Ошибки')}: ${c.stored.isEmpty ? tr('нет') : c.stored.join(', ')}');
      if (c.pending.isNotEmpty) b.write('\n${tr('Ожидающие')}: ${c.pending.join(', ')}');
      if (c.permanent.isNotEmpty) b.write('\n${tr('Постоянные')}: ${c.permanent.join(', ')}');
    }
    if (_live.isNotEmpty) {
      b.write('\n${tr('Датчики')}: ');
      b.write(kPids.where((p) => _live[p.pid] != null).map((p) => '${tr(p.name)} ${_live[p.pid]} ${tr(p.unit)}').join('; '));
    }
    if (_battery != null) b.write('\n${tr('Аккумулятор')}: $_battery');
    b.write('\n${tr('Марка и модель')}: ');
    chatDraft.value = b.toString();
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Widget _codeChips(String title, List<String> list, Color color) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          if (list.isEmpty)
            Text(tr('нет'), style: TextStyle(color: KColors.of(context).muted))
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in list)
                Chip(label: Text(c, style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1)), side: BorderSide(color: color)),
            ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('OBD2-сканер')), actions: [
        InfoButton(tr('OBD2-сканер'),
            tr('Нужен Bluetooth-адаптер ELM327 (продаётся в автомагазинах). Вставь его в разъём OBD2 под рулём, включи зажигание и один раз сопряги адаптер в настройках Bluetooth телефона (PIN обычно 1234 или 0000). Потом выбери его здесь. Адаптеры только с Wi-Fi или BLE пока не поддерживаются.')),
      ]),
      body: kIsWeb
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tr('OBD2-сканер работает в Android-приложении Kimaro. Здесь можно просто написать коды ошибок или симптомы в чат — Kimaro разберёт.'),
                    textAlign: TextAlign.center, style: TextStyle(color: k.muted)),
              ),
            )
          : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                ),
              if (_connected == null) ...[
                IosSection(
                  header: tr('Сопряжённые устройства'),
                  footer: tr('Не видишь адаптер? Сначала сопряги его в настройках Bluetooth телефона.'),
                  children: [
                    if (_devices.isEmpty)
                      ListTile(title: Text(tr('Нет сопряжённых устройств')), trailing: IconButton(icon: const Icon(Icons.refresh), onPressed: _busy ? null : _loadDevices)),
                    for (final d in _devices)
                      ListTile(
                        leading: Icon(Icons.bluetooth, color: k.muted),
                        title: Text(d.name),
                        subtitle: Text(d.address, style: TextStyle(color: k.muted)),
                        trailing: FilledButton(onPressed: _busy ? null : () => _connect(d), child: Text(tr('Подключить'))),
                      ),
                  ],
                ),
              ] else ...[
                IosSection(children: [
                  ListTile(
                    leading: const Icon(Icons.bluetooth_connected, color: Color(0xFF34C759)),
                    title: Text(_connected!),
                    subtitle: Text([_elm, if (_battery != null) '${tr('Аккумулятор')} $_battery'].whereType<String>().join(' · '), style: TextStyle(color: k.muted)),
                    trailing: TextButton(
                      onPressed: () async {
                        _timer?.cancel();
                        await Obd.disconnect();
                        setState(() {
                          _connected = null;
                          _liveOn = false;
                          _codes = null;
                          _live = {};
                        });
                      },
                      child: Text(tr('Отключить')),
                    ),
                  ),
                ]),
                IosSection(header: tr('Ошибки'), children: [
                  IosTile(icon: Icons.search, color: const Color(0xFFFF9500), title: tr('Прочитать ошибки'), onTap: _busy || _liveOn ? null : _read),
                  if (_codes != null) ...[
                    _codeChips(tr('Сохранённые (горит Check Engine)'), _codes!.stored, Colors.redAccent),
                    _codeChips(tr('Ожидающие (появились недавно)'), _codes!.pending, Colors.orangeAccent),
                    if (_codes!.permanent.isNotEmpty) _codeChips(tr('Постоянные (сбросом не убрать)'), _codes!.permanent, Colors.purpleAccent),
                    const SizedBox(height: 8),
                    IosTile(icon: Icons.delete_sweep, color: Colors.redAccent, title: tr('Сбросить ошибки'), danger: true, onTap: _busy || _liveOn ? null : _clear),
                  ],
                ]),
                IosSection(header: tr('Датчики'), children: [
                  IosTile(
                    icon: _liveOn ? Icons.pause : Icons.speed,
                    color: const Color(0xFF0A84FF),
                    title: _liveOn ? tr('Остановить') : tr('Смотреть датчики'),
                    onTap: _busy ? null : _toggleLive,
                  ),
                  for (final p in kPids)
                    if (_live[p.pid] != null)
                      ListTile(
                        dense: true,
                        title: Text(tr(p.name)),
                        trailing: Text('${_live[p.pid]} ${tr(p.unit)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      ),
                ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: FilledButton.icon(
                    onPressed: _codes == null && _live.isEmpty ? null : _askKimaro,
                    style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kOnAccent, minimumSize: const Size.fromHeight(48)),
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(tr('Разобрать с Kimaro')),
                  ),
                ),
              ],
            ]),
    );
  }
}
