import 'glass.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import 'business_screen.dart';
import 'business_work.dart';
import 'files.dart';
import 'i18n.dart';
import 'info_button.dart';
import 'theme.dart';

// Этап 4.3: заявки на МТО, зарплаты и отчёт за месяц, правила учёта, короткий отчёт за день.
// Деньги считает сервер по отметкам и правилам компании.

String reqStatus(String s) => switch (s) {
      'pending' => tr('Ждёт одобрения'),
      'approved' => tr('Одобрена — передана на склад'),
      'rejected' => tr('Отклонена'),
      'purchasing' => tr('Склад закупает'),
      'delivered' => tr('Передано'),
      _ => tr('Отменена'),
    };
Color reqColor(String s) => switch (s) {
      'pending' => Colors.orange,
      'approved' => Colors.blue,
      'purchasing' => Colors.purple,
      'delivered' => Colors.green,
      _ => Colors.grey,
    };

String _money(num? v, String cur) => v == null ? '—' : '${v.toStringAsFixed(v % 1 == 0 ? 0 : 2)} $cur';

// ---------------- Заявки на МТО ----------------
class RequestsPage extends StatefulWidget {
  const RequestsPage({super.key});
  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  List<Map>? _list;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await bizCall('requests');
    if (mounted) setState(() => _list = ((r['requests'] as List?) ?? const []).cast<Map>());
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _run(String action, Map<String, dynamic> args, String ok) async {
    setState(() => _busy = true);
    final r = await bizCall(action, args);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['error'] != null) {
      _snack(bizError(r['error'] as String));
      return;
    }
    _snack(ok);
    await _load();
  }

  Future<void> _create() async {
    final items = TextEditingController();
    final projects = ((await bizCall('projects'))['projects'] as List? ?? const []).cast<Map>();
    if (!mounted) return;
    String? project = projects.length == 1 ? projects.first['id'] as String : null;
    DateTime? needed;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => GlassDialog(
          title: Text(tr('Новая заявка')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: items,
                autofocus: true,
                maxLines: 4,
                maxLength: 2000,
                decoration: InputDecoration(labelText: tr('Что нужно'), hintText: tr('Например: кабель 3×2,5 — 100 м, автоматы 16А — 10 шт')),
              ),
              if (projects.isNotEmpty)
                DropdownButtonFormField<String?>(
                  initialValue: project,
                  decoration: InputDecoration(labelText: tr('Объект')),
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Без объекта'))),
                    for (final p in projects) DropdownMenuItem(value: p['id'] as String, child: Text(p['name'] as String)),
                  ],
                  onChanged: (v) => set(() => project = v),
                ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(needed == null ? tr('Когда нужно (необязательно)') : tr('Нужно к {0}', [_ymd(needed!)])),
                onTap: () async {
                  final d = await showDatePicker(
                    context: ctx,
                    firstDate: DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                    initialDate: needed ?? DateTime.now(),
                  );
                  if (d != null) set(() => needed = d);
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Отправить'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _run('request_create', {
      'items': items.text,
      if (project != null) 'project_id': project,
      if (needed != null) 'needed_by': _ymd(needed!),
    }, tr('Заявка отправлена директору'));
  }

  Future<void> _reject(Map r) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Отклонить заявку?')),
        content: TextField(controller: reason, maxLength: 500, decoration: InputDecoration(labelText: tr('Причина (увидит автор)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Отклонить'))),
        ],
      ),
    );
    if (ok == true) await _run('request_decide', {'id': r['id'], 'approve': false, 'reason': reason.text}, tr('Заявка отклонена'));
  }

  Widget _card(Map r) {
    final st = r['status'] as String;
    final muted = KColors.of(context).muted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: reqColor(st).withValues(alpha: .15), borderRadius: BorderRadius.circular(20)),
            child: Text(reqStatus(st), style: TextStyle(color: reqColor(st), fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          const Spacer(),
          Text(fmtDate((r['created_at'] as String).substring(0, 10)), style: TextStyle(color: muted, fontSize: 12)),
        ]),
        const SizedBox(height: 8),
        Text(r['items'] as String, style: const TextStyle(fontSize: 15, height: 1.35)),
        const SizedBox(height: 4),
        Text(
          [
            if (r['mine'] != true) r['author'] as String,
            if (r['needed_by'] != null) tr('нужно к {0}', [fmtDate(r['needed_by'] as String)]),
          ].join(' · '),
          style: TextStyle(color: muted, fontSize: 13),
        ),
        if (st == 'rejected' && (r['reject_reason'] as String?)?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('Причина: {0}', [r['reject_reason'] as String]), style: const TextStyle(color: kDanger, fontSize: 13)),
          ),
        if ((r['warehouse_note'] as String?)?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('Склад: {0}', [r['warehouse_note'] as String]), style: TextStyle(color: muted, fontSize: 13)),
          ),
        if (r['can_decide'] == true || r['can_progress'] == true || (r['mine'] == true && st == 'pending'))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              if (r['can_decide'] == true) ...[
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 38)),
                  onPressed: _busy ? null : () => _run('request_decide', {'id': r['id'], 'approve': true}, tr('Одобрено — заявка ушла на склад')),
                  child: Text(tr('Одобрить')),
                ),
                OutlinedButton(onPressed: _busy ? null : () => _reject(r), child: Text(tr('Отклонить'))),
              ],
              if (r['can_progress'] == true && st == 'approved')
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 38)),
                  onPressed: _busy ? null : () => _run('request_progress', {'id': r['id'], 'status': 'purchasing'}, tr('Отмечено: закупаем')),
                  child: Text(tr('Закупаем')),
                ),
              if (r['can_progress'] == true)
                OutlinedButton(
                  onPressed: _busy ? null : () => _run('request_progress', {'id': r['id'], 'status': 'delivered'}, tr('Отмечено: передано')),
                  child: Text(tr('Передано')),
                ),
              if (r['mine'] == true && st == 'pending')
                TextButton(
                  onPressed: _busy ? null : () => _run('request_cancel', {'id': r['id']}, tr('Заявка отменена')),
                  child: Text(tr('Отменить')),
                ),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final pending = list?.where((r) => r['can_decide'] == true).toList() ?? const [];
    final rest = list?.where((r) => r['can_decide'] != true).toList() ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text(tr('Заявки на МТО')), actions: [
        InfoButton(tr('Заявки на МТО'),
            tr('Если для работы нужны материалы или инструмент — напиши заявку. Её одобряет директор исполнительного отдела, потом склад закупает и передаёт. Ты видишь, на каком этапе твоя заявка.')),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: kAccent,
        foregroundColor: kOnAccent,
        onPressed: _busy ? null : _create,
        icon: const Icon(Icons.add),
        label: Text(tr('Заявка')),
      ),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                if (pending.isNotEmpty) IosSection(header: tr('Ждут твоего решения'), children: [for (final r in pending) _card(r)]),
                IosSection(
                  header: tr('Заявки'),
                  footer: rest.isEmpty ? tr('Заявок пока нет. Нажми «Заявка», чтобы попросить материалы.') : null,
                  children: [for (final r in rest) _card(r)],
                ),
              ]),
            ),
    );
  }
}

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// ---------------- Зарплаты и отчёт за месяц ----------------
class PayrollPage extends StatefulWidget {
  const PayrollPage({super.key});
  @override
  State<PayrollPage> createState() => _PayrollPageState();
}

class _PayrollPageState extends State<PayrollPage> {
  Map<String, dynamic>? _d;
  String? _month;
  bool _canEditRates = false;
  Map<String, Map> _rates = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([bizCall('payroll', {if (_month != null) 'month': _month}), bizCall('rates')]);
    if (!mounted) return;
    final rates = results[1];
    setState(() {
      _d = results[0];
      _month = results[0]['month'] as String? ?? _month;
      _canEditRates = rates['can_edit'] == true;
      _rates = {for (final p in ((rates['people'] as List?) ?? const []).cast<Map>()) p['member_id'] as String: p};
    });
  }

  void _shift(int delta) {
    final p = (_month ?? '').split('-');
    if (p.length != 2) return;
    var y = int.parse(p[0]), m = int.parse(p[1]) + delta;
    if (m == 0) { y--; m = 12; }
    if (m == 13) { y++; m = 1; }
    setState(() { _month = '$y-${m.toString().padLeft(2, '0')}'; _d = null; });
    _load();
  }

  String get _cur => ((_d?['rules'] as Map?)?['currency'] as String?) ?? 'AED';

  Future<void> _editRate(Map row) async {
    final r = _rates[row['member_id']] ?? row;
    final hourly = TextEditingController(text: r['hourly']?.toString() ?? '');
    final daily = TextEditingController(text: r['daily']?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Ставка: {0}', [(row['name'] as String).isEmpty ? row['email'] as String : row['name'] as String])),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: hourly, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('В час, {0}', [_cur]))),
          TextField(controller: daily, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('В день, {0}', [_cur]))),
          const SizedBox(height: 8),
          Text(tr('Можно заполнить одно или оба поля. Пустое поле — не платим по этой ставке.'), style: const TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Сохранить'))),
        ],
      ),
    );
    if (ok != true) return;
    double? parse(String s) => s.trim().isEmpty ? null : double.tryParse(s.trim().replaceAll(',', '.'));
    final res = await bizCall('rate_save', {'member_id': row['member_id'], 'hourly': parse(hourly.text), 'daily': parse(daily.text)});
    if (!mounted) return;
    if (res['error'] != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['error'] == 'rate' ? tr('Проверь ставку — нужно число.') : bizError(res['error'] as String))));
      return;
    }
    _load();
  }

  Future<void> _export() async {
    final rows = ((_d?['rows'] as List?) ?? const []).cast<Map>();
    final b = StringBuffer('\uFEFF${[tr('Сотрудник'), tr('Почта'), tr('Дней'), tr('Часов'), tr('В час'), tr('В день'), tr('К выплате')].join(';')}\n');
    for (final r in rows) {
      b.writeln([
        r['name'], r['email'], r['days'], ((r['minutes_paid'] as int) / 60).toStringAsFixed(2),
        r['hourly'] ?? '', r['daily'] ?? '', r['pay'] ?? '',
      ].map((v) => '"${'$v'.replaceAll('"', '""')}"').join(';'));
    }
    await saveBytes('kimaro-payroll-$_month', 'csv', Uint8List.fromList(utf8.encode(b.toString())), mime: MimeType.csv);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final rows = ((d?['rows'] as List?) ?? const []).cast<Map>();
    final muted = KColors.of(context).muted;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Зарплаты')), actions: [
        IconButton(
          tooltip: tr('Правила учёта'),
          icon: const Icon(Icons.rule),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RulesPage()));
            _load();
          },
        ),
        if (rows.isNotEmpty && d?['total'] != null)
          IconButton(tooltip: tr('Скачать таблицу'), icon: const Icon(Icons.download), onPressed: _export),
      ]),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : d['error'] != null
              ? Center(child: Text(bizError(d['error'] as String)))
              : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Row(children: [
                      IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
                      Expanded(
                        child: Text(_monthTitle(_month ?? ''), textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ),
                      IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => _shift(1)),
                    ]),
                  ),
                  if (d['total'] != null)
                    IosSection(children: [
                      ListTile(
                        leading: Icon(Icons.payments, color: kAccent),
                        title: Text(tr('Итого к выплате')),
                        trailing: Text(_money(d['total'] as num?, _cur), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ),
                      if ((d['missing_rates'] as int? ?? 0) > 0)
                        ListTile(
                          leading: const Icon(Icons.warning_amber, color: Colors.orange),
                          title: Text(tr('У {0} человек не вписана ставка', ['${d['missing_rates']}'])),
                          subtitle: _canEditRates ? Text(tr('Нажми на человека, чтобы вписать')) : null,
                        ),
                    ]),
                  IosSection(
                    header: tr('Сотрудники'),
                    footer: tr('Kimaro считает время по отметкам прихода и ухода и по правилам учёта вашей компании (кнопка вверху).'),
                    children: [
                      for (final r in rows)
                        ListTile(
                          title: Text((r['name'] as String).isEmpty ? r['email'] as String : r['name'] as String),
                          subtitle: Text([
                            tr('дней: {0}', ['${r['days']}']),
                            fmtMinutes(r['minutes_paid'] as int),
                            if ((r['open_shifts'] as int? ?? 0) > 0) tr('открытых смен: {0}', ['${r['open_shifts']}']),
                            if (r['hourly'] != null) '${_money(r['hourly'] as num, _cur)}/${tr('ч')}',
                            if (r['daily'] != null) '${_money(r['daily'] as num, _cur)}/${tr('день')}',
                          ].join(' · '), style: TextStyle(color: muted)),
                          trailing: r['pay'] == null && d['total'] == null
                              ? null
                              : Text(_money(r['pay'] as num?, _cur), style: const TextStyle(fontWeight: FontWeight.w600)),
                          onTap: _canEditRates ? () => _editRate(r) : null,
                        ),
                    ],
                  ),
                ]),
    );
  }
}

String _monthTitle(String ym) {
  const ru = ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'];
  final p = ym.split('-');
  if (p.length != 2) return ym;
  return '${tr(ru[int.parse(p[1]) - 1])} ${p[0]}';
}

// ---------------- Правила учёта ----------------
class RulesPage extends StatefulWidget {
  const RulesPage({super.key});
  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  Map<String, dynamic>? _r;
  bool _can = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    bizCall('rules').then((d) {
      if (mounted) setState(() { _r = Map<String, dynamic>.from((d['rules'] as Map?) ?? const {}); _can = d['can_edit'] == true; });
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final d = await bizCall('rules_save', {'rules': _r});
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(d['error'] != null ? bizError(d['error'] as String) : tr('Правила сохранены'))));
    if (d['error'] == null) Navigator.pop(context);
  }

  Widget _num(String key, String title, String help, {required int min, required int max, String unit = ''}) {
    final v = (_r?[key] as num?)?.toInt() ?? 0;
    return ListTile(
      title: Text(title),
      subtitle: Text('$v $unit'.trim()),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        InfoButton(title, help),
        if (_can) ...[
          IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: v <= min ? null : () => setState(() => _r![key] = (v - _step(key)).clamp(min, max))),
          IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: v >= max ? null : () => setState(() => _r![key] = (v + _step(key)).clamp(min, max))),
        ],
      ]),
    );
  }

  int _step(String key) => key == 'max_shift_hours' ? 1 : 15;

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Правила учёта'))),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              if (!_can)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(tr('Правила меняют главный и директор бухгалтерии.'), style: TextStyle(color: KColors.of(context).muted)),
                ),
              IosSection(header: tr('Обед'), children: [
                ListTile(
                  title: Text(tr('Вычитать обед')),
                  trailing: InfoButton(tr('Вычитать обед'),
                      tr('Многие компании не платят за обед. Выбери, как его учитывать: не вычитать вовсе, вычитать каждый рабочий день (даже если человек не уходил на обед) или только когда день длиннее заданного времени.')),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'none', label: Text(tr('Нет'))),
                      ButtonSegment(value: 'always', label: Text(tr('Каждый день'))),
                      ButtonSegment(value: 'if_longer', label: Text(tr('Если день длинный'))),
                    ],
                    selected: {r['lunch_mode'] as String? ?? 'none'},
                    onSelectionChanged: _can ? (s) => setState(() => r['lunch_mode'] = s.first) : null,
                  ),
                ),
                if (r['lunch_mode'] != 'none')
                  _num('lunch_minutes', tr('Длина обеда'), tr('Сколько минут вычитать за обед.'), min: 0, max: 240, unit: tr('мин')),
                if (r['lunch_mode'] == 'if_longer')
                  _num('lunch_after_minutes', tr('Вычитать, если день дольше'),
                      tr('Обед вычитается, только если человек отработал за день больше этого времени.'), min: 0, max: 1440, unit: tr('мин')),
              ]),
              IosSection(header: tr('Время'), children: [
                ListTile(
                  title: Text(tr('Округлять время за день')),
                  subtitle: Text((r['round_minutes'] as int? ?? 0) == 0 ? tr('Не округлять') : tr('вниз до {0} мин', ['${r['round_minutes']}'])),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    InfoButton(tr('Округлять время за день'),
                        tr('Например, при округлении до 15 минут 7 ч 52 мин превратятся в 7 ч 45 мин. Так проще считать и проверять.')),
                    if (_can)
                      DropdownButton<int>(
                        value: r['round_minutes'] as int? ?? 0,
                        underline: const SizedBox(),
                        items: [for (final m in [0, 5, 10, 15, 30, 60]) DropdownMenuItem(value: m, child: Text(m == 0 ? '—' : '$m'))],
                        onChanged: (v) => setState(() => r['round_minutes'] = v ?? 0),
                      ),
                  ]),
                ),
                _num('max_shift_hours', tr('Максимум за одну смену'),
                    tr('Если человек забыл отметить уход, смена посчитается не больше этого времени. Директор может закрыть смену вручную.'),
                    min: 1, max: 24, unit: tr('ч')),
                _num('day_min_minutes', tr('Рабочий день — от'),
                    tr('Для оплаты «в день»: день считается рабочим, если человек отработал хотя бы столько.'), min: 0, max: 1440, unit: tr('мин')),
                SwitchListTile(
                  title: Text(tr('Учитывать незакрытые смены')),
                  subtitle: Text(tr('Пока человек на смене, время идёт в отчёт')),
                  value: r['count_open'] as bool? ?? true,
                  onChanged: _can ? (v) => setState(() => r['count_open'] = v) : null,
                ),
              ]),
              IosSection(header: tr('Компания'), children: [
                ListTile(
                  title: Text(tr('Часовой пояс')),
                  subtitle: Text(r['timezone'] as String? ?? 'Asia/Dubai'),
                  trailing: InfoButton(tr('Часовой пояс'), tr('По нему Kimaro решает, где кончается один рабочий день и начинается другой.')),
                ),
                ListTile(
                  title: Text(tr('Валюта')),
                  trailing: _can
                      ? DropdownButton<String>(
                          value: r['currency'] as String? ?? 'AED',
                          underline: const SizedBox(),
                          items: [for (final c in ['AED', 'USD', 'EUR', 'SAR', 'INR', 'RUB', 'KZT', 'UZS', 'TRY', 'GBP'])
                            DropdownMenuItem(value: c, child: Text(c))],
                          onChanged: (v) => setState(() => r['currency'] = v ?? 'AED'),
                        )
                      : Text(r['currency'] as String? ?? 'AED'),
                ),
              ]),
              if (_can)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Сохранить правила'))),
                ),
            ]),
    );
  }
}

// ---------------- Короткий отчёт за день ----------------
class DayReportPage extends StatefulWidget {
  const DayReportPage({super.key});
  @override
  State<DayReportPage> createState() => _DayReportPageState();
}

class _DayReportPageState extends State<DayReportPage> {
  Map<String, dynamic>? _d;
  DateTime _date = DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await bizCall('report_day', {'date': _ymd(_date)});
    if (mounted) setState(() => _d = d);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final depts = ((d?['departments'] as List?) ?? const []).cast<Map>();
    final muted = KColors.of(context).muted;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Отчёт за день')), actions: [
        InfoButton(tr('Отчёт за день'),
            tr('Коротко о дне: кто работал, сколько часов, сколько задач сделано, сколько заявок пришло и кто не отметился. Главный отчёт с зарплатами — в разделе «Зарплаты».')),
      ]),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Row(children: [
                  IconButton(icon: const Icon(Icons.chevron_left), onPressed: () { setState(() { _date = _date.subtract(const Duration(days: 1)); _d = null; }); _load(); }),
                  Expanded(child: Text(fmtDate(_ymd(_date)), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _ymd(_date) == _ymd(DateTime.now())
                        ? null
                        : () { setState(() { _date = _date.add(const Duration(days: 1)); _d = null; }); _load(); },
                  ),
                ]),
              ),
              if (depts.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(tr('За этот день данных нет.'), textAlign: TextAlign.center)),
              for (final dep in depts)
                IosSection(header: (dep['name'] as String?) ?? tr('Руководство'), children: [
                  ListTile(
                    leading: Icon(Icons.groups, color: kAccent),
                    title: Text(tr('Работали: {0} из {1}', ['${dep['worked']}', '${dep['people']}'])),
                    subtitle: Text([
                      tr('время: {0}', [fmtMinutes(dep['minutes'] as int)]),
                      tr('задачи: {0} из {1}', ['${dep['tasks_done']}', '${dep['tasks_total']}']),
                      tr('заявок: {0}', ['${dep['requests']}']),
                    ].join(' · '), style: TextStyle(color: muted)),
                  ),
                  if ((dep['absent'] as List).isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.person_off_outlined, color: kDanger),
                      title: Text(tr('Не отметились')),
                      subtitle: Text((dep['absent'] as List).join(', ')),
                    ),
                ]),
            ]),
    );
  }
}
