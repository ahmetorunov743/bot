import 'glass.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'business_screen.dart';
import 'i18n.dart';
import 'info_button.dart';
import 'theme.dart';

/// Текущая точка телефона. Возвращает позицию или код ошибки.
Future<(Position?, String?)> currentPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return (null, 'gps_off');
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return (null, 'gps_denied');
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)),
    );
    return (p, null);
  } catch (_) {
    return (null, 'gps_fail');
  }
}

String workError(Map r) => switch (r['error']) {
      'gps_off' => tr('Включи геолокацию на телефоне.'),
      'gps_denied' => tr('Разреши Kimaro доступ к геолокации в настройках телефона.'),
      'gps_fail' => tr('Не получилось определить, где ты. Выйди на открытое место и попробуй ещё раз.'),
      'not_on_site' => tr('Ты не на объекте: до него {0} м. Отметиться можно, только когда ты на месте.', ['${r['distance_m'] ?? '?'}']),
      'already_on_shift' => tr('Ты уже на смене.'),
      'not_on_shift' => tr('Смена не открыта.'),
      'location' => tr('Укажи точку объекта.'),
      _ => bizError(r['error'] as String? ?? 'server'),
    };

String fmtMinutes(int m) => m < 60
    ? tr('{0} мин', ['$m'])
    : m % 60 == 0
        ? tr('{0} ч', ['${m ~/ 60}'])
        : tr('{0} ч {1} мин', ['${m ~/ 60}', '${m % 60}']);
String fmtDate(String ymd) {
  final p = ymd.split('-');
  return p.length == 3 ? '${p[2]}.${p[1]}' : ymd;
}

String fmtTime(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Моя смена: отметка прихода и ухода по геолокации объекта. Каждый отмечается сам за себя.
class ShiftCard extends StatefulWidget {
  const ShiftCard({super.key, this.onChanged});
  final VoidCallback? onChanged;
  @override
  State<ShiftCard> createState() => _ShiftCardState();
}

class _ShiftCardState extends State<ShiftCard> {
  Map<String, dynamic>? _d;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await bizCall('shift');
    if (mounted) setState(() => _d = d);
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _mark(bool inOut) async {
    final projects = ((_d?['projects'] as List?) ?? const []).cast<Map>();
    String? projectId;
    if (inOut) {
      if (projects.isEmpty) {
        _snack(tr('Объектов пока нет. Попроси директора добавить объект с локацией.'));
        return;
      }
      projectId = projects.length == 1
          ? projects.first['id'] as String
          : await showDialog<String>(
              context: context,
              builder: (ctx) => SimpleDialog(
                title: Text(tr('Где ты работаешь?')),
                children: [
                  for (final p in projects)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(ctx, p['id'] as String),
                      child: ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(p['name'] as String),
                        subtitle: p['address'] == null ? null : Text(p['address'] as String),
                      ),
                    ),
                ],
              ),
            );
      if (projectId == null) return;
    }
    setState(() => _busy = true);
    final (pos, err) = await currentPosition();
    if (pos == null) {
      if (mounted) setState(() => _busy = false);
      _snack(workError({'error': err}));
      return;
    }
    final r = await bizCall(inOut ? 'check_in' : 'check_out', {
      if (projectId != null) 'project_id': projectId,
      'lat': pos.latitude,
      'lng': pos.longitude,
      'accuracy': pos.accuracy,
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['error'] != null) {
      _snack(workError(r));
      return;
    }
    _snack(inOut ? tr('Приход отмечен. Хорошей смены!') : tr('Уход отмечен. Спасибо за работу!'));
    await _load();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final open = _d?['open'] as Map?;
    final project = (open?['biz_projects'] as Map?)?['name'] as String?;
    return IosSection(
      header: tr('Моя смена'),
      footer: tr('Отметиться можно, только когда ты на объекте. Каждый отмечается сам за себя.'),
      children: [
        ListTile(
          leading: Icon(open != null ? Icons.work : Icons.work_off_outlined, color: open != null ? Colors.green.shade400 : null),
          title: Text(open != null ? tr('На смене с {0}', [fmtTime(open['check_in'] as String?)]) : tr('Не на смене')),
          subtitle: project == null ? null : Text(project),
          trailing: InfoButton(tr('Учёт времени'),
              tr('Когда приходишь на объект, нажми «Отметить приход», когда уходишь — «Отметить уход». Kimaro проверит по геолокации, что ты на месте, посчитает отработанное время, а директор увидит это в живой панели.')),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: SizedBox(
            width: double.infinity,
            child: _d == null || _busy
                ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()))
                : open == null
                    ? FilledButton.icon(onPressed: () => _mark(true), icon: const Icon(Icons.login), label: Text(tr('Отметить приход')))
                    : OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                        onPressed: () => _mark(false),
                        icon: const Icon(Icons.logout),
                        label: Text(tr('Отметить уход')),
                      ),
          ),
        ),
      ],
    );
  }
}

/// Объекты (проекты) с локацией — создаёт директор или руководство.
class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key, required this.canEdit, this.departments = const [], this.lead = false});
  final bool canEdit;
  final bool lead;
  final List<Map<String, dynamic>> departments;
  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  List<Map>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await bizCall('projects');
    if (mounted) setState(() => _list = ((r['projects'] as List?) ?? const []).cast<Map>());
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _edit(Map? p) async {
    final name = TextEditingController(text: p?['name'] as String? ?? '');
    final address = TextEditingController(text: p?['address'] as String? ?? '');
    final radius = TextEditingController(text: '${p?['radius_m'] ?? 150}');
    double? lat = (p?['lat'] as num?)?.toDouble(), lng = (p?['lng'] as num?)?.toDouble();
    String? dept = p?['department_id'] as String?;
    var locating = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => GlassDialog(
          title: Text(p == null ? tr('Новый объект') : tr('Объект')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: name, maxLength: 80, decoration: InputDecoration(labelText: tr('Название'))),
              TextField(controller: address, maxLength: 200, decoration: InputDecoration(labelText: tr('Адрес (необязательно)'))),
              const SizedBox(height: 8),
              Text(lat == null ? tr('Точка не выбрана') : '${lat!.toStringAsFixed(5)}, ${lng!.toStringAsFixed(5)}',
                  style: TextStyle(color: KColors.of(ctx).muted)),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: locating
                    ? null
                    : () async {
                        set(() => locating = true);
                        final (pos, err) = await currentPosition();
                        set(() {
                          locating = false;
                          if (pos != null) {
                            lat = pos.latitude;
                            lng = pos.longitude;
                          }
                        });
                        if (pos == null) _snack(workError({'error': err}));
                      },
                icon: locating
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location),
                label: Text(tr('Я на объекте — взять мою точку')),
              ),
              TextField(
                controller: radius,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('Радиус, м'), helperText: tr('Насколько далеко от точки можно отметиться')),
              ),
              if (widget.lead)
                DropdownButtonFormField<String?>(
                  initialValue: dept,
                  decoration: InputDecoration(labelText: tr('Отдел')),
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Вся компания'))),
                    for (final d in widget.departments) DropdownMenuItem(value: d['id'] as String, child: Text(d['name'] as String)),
                  ],
                  onChanged: (v) => set(() => dept = v),
                ),
            ]),
          ),
          actions: [
            if (p != null)
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx, false);
                  final r = await bizCall('project_archive', {'id': p['id']});
                  if (r['error'] != null) _snack(workError(r));
                  _load();
                },
                child: Text(tr('Убрать'), style: const TextStyle(color: kDanger)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Сохранить'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final r = await bizCall('project_save', {
      if (p != null) 'id': p['id'],
      'name': name.text,
      'address': address.text,
      'lat': lat,
      'lng': lng,
      'radius_m': int.tryParse(radius.text) ?? 150,
      'department_id': dept,
    });
    if (r['error'] != null) _snack(workError(r));
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Объекты')), actions: [
          InfoButton(tr('Объекты'),
              tr('Объект — это место работы: стройка, склад, офис клиента. Укажи точку и радиус — сотрудники смогут отметить приход и уход, только когда они там.')),
        ]),
        floatingActionButton: widget.canEdit
            ? FloatingActionButton.extended(onPressed: () => _edit(null), icon: const Icon(Icons.add_location_alt), label: Text(tr('Объект')))
            : null,
        body: _list == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(children: [
                IosSection(
                  footer: _list!.isEmpty ? tr('Объектов пока нет.') : null,
                  children: [
                    for (final p in _list!)
                      ListTile(
                        leading: Icon(Icons.place, color: kAccent),
                        title: Text(p['name'] as String),
                        subtitle: Text([if (p['address'] != null) p['address'], tr('радиус {0} м', ['${p['radius_m']}'])].join(' · ')),
                        trailing: widget.canEdit ? const Icon(Icons.edit_outlined, size: 18) : null,
                        onTap: widget.canEdit ? () => _edit(p) : null,
                      ),
                  ],
                ),
              ]),
      );
}

/// Задачи на день / неделю / месяц. Свои — или человека, которым руководишь.
class TasksPage extends StatefulWidget {
  const TasksPage({super.key, this.memberId, this.name, this.canAssign = false, this.onShift});
  final String? memberId;
  final String? name;
  final bool canAssign; // руководитель смотрит задачи своего человека
  final bool? onShift;
  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  String _period = 'day';
  List<Map>? _tasks;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await bizCall('tasks', {'period': _period, if (widget.memberId != null) 'member_id': widget.memberId});
    if (mounted) setState(() => _tasks = ((r['tasks'] as List?) ?? const []).cast<Map>());
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _add() async {
    final title = TextEditingController();
    final details = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => GlassDialog(
        title: Text(tr('Новая задача')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, autofocus: true, maxLength: 200, decoration: InputDecoration(labelText: tr('Что сделать'))),
          TextField(controller: details, maxLines: 3, maxLength: 2000, decoration: InputDecoration(labelText: tr('Подробности (необязательно)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Добавить'))),
        ],
      ),
    );
    if (ok != true) return;
    final r = await bizCall('task_save', {
      'title': title.text,
      'details': details.text,
      'period': _period,
      if (widget.memberId != null) 'assignee_id': widget.memberId,
    });
    if (r['error'] != null) _snack(bizError(r['error'] as String));
    _load();
  }

  Future<void> _closeShift() async {
    final r = await bizCall('shift_close', {'member_id': widget.memberId});
    _snack(r['error'] != null ? workError(r) : tr('Смена закрыта'));
  }

  @override
  Widget build(BuildContext context) {
    final muted = KColors.of(context).muted;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name ?? tr('Мои задачи')), actions: [
        InfoButton(tr('Задачи'),
            tr('Задачи на день, неделю и месяц. Директор ставит задачи своим людям, человек отмечает выполнение — и директор сразу видит это в живой панели.')),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add_task), label: Text(tr('Задача'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'day', label: Text(tr('День'))),
              ButtonSegment(value: 'week', label: Text(tr('Неделя'))),
              ButtonSegment(value: 'month', label: Text(tr('Месяц'))),
            ],
            selected: {_period},
            onSelectionChanged: (s) {
              setState(() {
                _period = s.first;
                _tasks = null;
              });
              _load();
            },
          ),
        ),
        if (widget.canAssign && widget.onShift == true)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: OutlinedButton.icon(onPressed: _closeShift, icon: const Icon(Icons.timer_off_outlined), label: Text(tr('Закрыть забытую смену'))),
          ),
        if (_tasks == null)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else
          IosSection(
            footer: _tasks!.isEmpty ? tr('Задач нет.') : null,
            children: [
              for (final t in _tasks!)
                CheckboxListTile(
                  value: t['done_at'] != null,
                  activeColor: kAccent,
                  checkColor: kOnAccent,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(t['title'] as String,
                      style: TextStyle(decoration: t['done_at'] != null ? TextDecoration.lineThrough : null)),
                  subtitle: Text(
                    [
                      if (t['details'] != null) t['details'] as String,
                      tr('до {0}', [fmtDate(t['due'] as String)]),
                    ].where((e) => e.isNotEmpty).join(' · '),
                    style: TextStyle(color: muted),
                  ),
                  onChanged: (v) async {
                    final r = await bizCall('task_done', {'id': t['id'], 'done': v == true});
                    if (r['error'] != null) _snack(bizError(r['error'] as String));
                    _load();
                  },
                ),
            ],
          ),
      ]),
    );
  }
}
