import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'i18n.dart';
import 'business_data.dart';
import 'business_money.dart';
import 'business_work.dart';
import 'info_button.dart';
import 'main.dart';
import 'subscription_screen.dart';
import 'theme.dart';

/// Бизнес: компания, отделы, роли, приглашения, живая панель.
/// Всё идёт через функцию business — она сама проверяет, кому что можно видеть.
Future<Map<String, dynamic>> bizCall(String action, [Map<String, dynamic> args = const {}]) async {
  try {
    final r = await supa.functions.invoke('business', body: {'action': action, ...args}).timeout(const Duration(seconds: 30));
    return r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{};
  } on FunctionException catch (e) {
    final d = e.details is Map ? e.details as Map : const {};
    return {'error': d['error'] ?? 'server'};
  } catch (_) {
    return {'error': 'network'};
  }
}

String bizError(String code) => switch (code) {
      'no_subscription' => tr('Подписка Бизнес не активна. Оформить её можно на сайте Kimaro.'),
      'already_member' => tr('Ты уже состоишь в компании.'),
      'name' => tr('Впиши название.'),
      'email' => tr('Проверь почту — похоже, в ней ошибка.'),
      'department' => tr('Выбери отдел.'),
      'dept_has_director' => tr('В этом отделе уже есть директор.'),
      'dept_needs_director' => tr('Сначала назначь отделу директора — исполнителей добавляют после него.'),
      'director_has_people' => tr('У этого директора есть люди в отделе. Сначала назначь отделу нового директора.'),
      'dept_not_empty' => tr('В отделе есть люди. Сначала переведи их в другой отдел.'),
      'no_director_seats' => tr('Свободных мест директора нет. Добавь места в подписке.'),
      'no_member_seats' => tr('Свободных мест исполнителя нет. Добавь места в подписке.'),
      'exists' => tr('Этот человек уже в списке.'),
      'owner_fixed' => tr('Главного нельзя убрать — роль можно только передать.'),
      'owner_invite' => tr('Тебя назначили главным. Если это ошибка — напиши тому, кто оформил подписку.'),
      'too_early' => tr('Передать роль главного можно через 30 дней после регистрации компании.'),
      'too_many' => tr('Слишком много отделов.'),
      'forbidden' => tr('Это может сделать только главный.'),
      'network' => tr('Нет связи. Проверь интернет и попробуй ещё раз.'),
      _ => tr('Что-то пошло не так. Попробуй ещё раз.'),
    };

String roleName(String r) => switch (r) {
      'owner' => tr('Главный'),
      'ceo' => tr('Генеральный директор'),
      'director' => tr('Директор отдела'),
      _ => tr('Исполнитель'),
    };

const kDeptKinds = ['exec', 'sales', 'warehouse', 'accounting', 'hr', 'other'];
String kindName(String k) => switch (k) {
      'exec' => tr('Исполнительный'),
      'sales' => tr('Продажи'),
      'warehouse' => tr('Склад'),
      'accounting' => tr('Бухгалтерия'),
      'hr' => tr('Кадры (HR)'),
      _ => tr('Другой'),
    };
IconData kindIcon(String k) => switch (k) {
      'exec' => Icons.engineering,
      'sales' => Icons.storefront,
      'warehouse' => Icons.inventory_2,
      'accounting' => Icons.calculate,
      'hr' => Icons.badge,
      _ => Icons.groups,
    };

class BusinessScreen extends StatefulWidget {
  const BusinessScreen({super.key});
  @override
  State<BusinessScreen> createState() => _BusinessScreenState();
}

class _BusinessScreenState extends State<BusinessScreen> {
  Map<String, dynamic>? _me;
  bool _busy = false;
  final _panelKey = GlobalKey<_BusinessPanelState>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await bizCall('me');
    if (mounted) setState(() => _me = m);
    _panelKey.currentState?.refresh();
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<bool> _run(String action, Map<String, dynamic> args, {String? ok}) async {
    setState(() => _busy = true);
    final r = await bizCall(action, args);
    if (!mounted) return false;
    setState(() => _busy = false);
    if (r['error'] != null) {
      _snack(bizError(r['error'] as String));
      return false;
    }
    if (ok != null) _snack(ok);
    await _load();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    final company = me?['company'] as Map?;
    return Scaffold(
      appBar: AppBar(title: Text(company?['name'] as String? ?? tr('Бизнес'))),
      body: me == null
          ? const Center(child: CircularProgressIndicator())
          : me['error'] != null && company == null
              ? _errorView(me['error'] as String)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      if (_busy) const LinearProgressIndicator(minHeight: 2),
                      ..._invites(),
                      if (company == null && me['can_create'] == true) _createCard(),
                      if (company == null && me['can_create'] != true && ((me['invites'] as List?) ?? const []).isEmpty) _noBusiness(),
                      if (company != null) ..._companyView(company),
                    ],
                  ),
                ),
    );
  }

  Widget _errorView(String code) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(bizError(code), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            TextButton(onPressed: () { setState(() => _me = null); _load(); }, child: Text(tr('Повторить'))),
          ]),
        ),
      );

  // ---------- приглашения ----------
  List<Widget> _invites() {
    final list = (_me?['invites'] as List?) ?? const [];
    if (list.isEmpty) return const [];
    return [
      IosSection(
        header: tr('Приглашения'),
        children: [
          for (final raw in list)
            Builder(builder: (_) {
              final i = Map<String, dynamic>.from(raw as Map);
              final comp = (i['companies'] as Map?)?['name'] as String? ?? '';
              final dept = (i['departments'] as Map?)?['name'] as String?;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('Компания «{0}» приглашает тебя', [comp]), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text([roleName(i['role'] as String), if (dept != null) dept, if (i['title'] != null) i['title']].join(' · '),
                      style: TextStyle(color: KColors.of(context).muted)),
                  const SizedBox(height: 10),
                  Row(children: [
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: _busy ? null : () => _run('accept', {'id': i['id']}, ok: tr('Добро пожаловать в команду!')),
                      child: Text(tr('Принять')),
                    ),
                    const SizedBox(width: 8),
                    if (i['role'] != 'owner')
                      TextButton(
                        onPressed: _busy ? null : () => _run('decline', {'id': i['id']}),
                        child: Text(tr('Отказаться')),
                      ),
                  ]),
                ]),
              );
            }),
        ],
      ),
    ];
  }

  // ---------- нет Бизнеса ----------
  Widget _noBusiness() => IosSection(
        header: tr('Kimaro для бизнеса'),
        footer: tr('Если тебя пригласили в компанию, войди с той почтой, на которую пришло приглашение.'),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                tr('Kimaro помогает вести компанию: отделы и роли, учёт рабочего времени, задачи, заявки на материалы, зарплаты и отчёты — всё в одном месте.'),
                style: const TextStyle(fontSize: 15, height: 1.4),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
                child: Text(tr('Подключить Бизнес')),
              ),
            ]),
          ),
        ],
      );

  // ---------- создать компанию ----------
  final _name = TextEditingController();
  final _ownerEmail = TextEditingController();
  bool _iAmOwner = true;

  Widget _createCard() => IosSection(
        header: tr('Шаг 1 — компания'),
        footer: tr('Главный — это директор или главный менеджер. Только он создаёт отделы и раздаёт роли. Передать эту роль другому можно через 30 дней.'),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Подписка оплачена — осталось завести компанию. Я помогу на каждом шаге.'),
                  style: const TextStyle(fontSize: 15, height: 1.4)),
              const SizedBox(height: 14),
              TextField(controller: _name, maxLength: 80, decoration: InputDecoration(labelText: tr('Название компании'))),
              Row(children: [
                Expanded(child: Text(tr('Кто главный?'), style: const TextStyle(fontWeight: FontWeight.w600))),
                InfoButton(tr('Кто главный?'),
                    tr('Главный управляет компанией в Kimaro: создаёт отделы (например, продажи, склад, бухгалтерия), назначает директоров и сотрудников, видит всю компанию в живой панели. Обычно это владелец, директор или главный менеджер.')),
              ]),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tr('Я'))),
                  ButtonSegment(value: false, label: Text(tr('Другой человек'))),
                ],
                selected: {_iAmOwner},
                onSelectionChanged: (s) => setState(() => _iAmOwner = s.first),
              ),
              if (!_iAmOwner) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _ownerEmail,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(labelText: tr('Почта главного'), helperText: tr('Ему придёт приглашение в Kimaro')),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run('create', {
                            'name': _name.text,
                            if (!_iAmOwner) 'owner_email': _ownerEmail.text,
                          }, ok: tr('Компания создана!')),
                  child: Text(tr('Создать компанию')),
                ),
              ),
            ]),
          ),
        ],
      );

  // ---------- компания ----------
  List<Widget> _companyView(Map company) {
    final role = _me!['role'] as String;
    final depts = ((_me!['departments'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return [
      IosSection(children: [
        ListTile(
          leading: CircleAvatar(backgroundColor: kAccent, foregroundColor: kOnAccent, child: const Icon(Icons.apartment)),
          title: Text(company['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(roleName(role)),
          trailing: InfoButton(roleName(role), switch (role) {
            'owner' => tr('Ты главный: создаёшь отделы, назначаешь директоров и сотрудников, видишь всю компанию и можешь открыть любой отдел.'),
            'ceo' => tr('Ты генеральный директор: видишь всех директоров отделов и можешь открыть любой отдел, чтобы посмотреть, как работают люди.'),
            'director' => tr('Ты директор отдела: видишь в живой панели только своих людей — кто работает, кто не отметился, кто чем занят.'),
            _ => tr('Ты исполнитель: спрашивай Kimaro, если что-то непонятно, отмечай приход и уход, отправляй заявки на материалы.'),
          }),
        ),
      ]),
      ShiftCard(onChanged: () => _panelKey.currentState?.refresh()),
      IosSection(header: tr('Работа'), children: [
        IosTile(
          icon: Icons.checklist,
          color: const Color(0xFF34C759),
          title: tr('Мои задачи'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TasksPage())),
        ),
        IosTile(
          icon: Icons.place,
          color: const Color(0xFFFF3B30),
          title: tr('Объекты'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ProjectsPage(canEdit: role != 'member', lead: role == 'owner' || role == 'ceo', departments: depts),
          )),
        ),
        IosTile(
          icon: Icons.inventory,
          color: const Color(0xFFFF9500),
          title: tr('Заявки на МТО'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RequestsPage())),
        ),
        IosTile(
          icon: Icons.today,
          color: const Color(0xFF5AC8FA),
          title: tr('Отчёт за день'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DayReportPage())),
        ),
        IosTile(
          icon: Icons.payments,
          color: const Color(0xFF30B0C7),
          title: role == 'member' ? tr('Мои часы и зарплата') : tr('Зарплаты и отчёт за месяц'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PayrollPage())),
        ),
        if (role == 'owner' || role == 'ceo')
          IosTile(
            icon: Icons.folder_shared,
            color: const Color(0xFF5856D6),
            title: tr('Данные компании'),
            subtitle: company['data_source'] == 'local' ? tr('Локально на компьютере') : tr('Google Диск'),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => DataPage(companyId: company['id'] as String)))
                .then((_) => _load()),
          ),
      ]),
      if (role == 'owner') ..._ownerTools(depts),
      BusinessPanel(key: _panelKey, onChanged: _load, owner: role == 'owner', departments: depts, viewerRole: role),
    ];
  }

  List<Widget> _ownerTools(List<Map<String, dynamic>> depts) {
    final seats = Map<String, dynamic>.from((_me!['seats'] as Map?) ?? const {});
    final used = Map<String, dynamic>.from((seats['used'] as Map?) ?? const {});
    return [
      IosSection(
        header: tr('Управление'),
        children: [
          IosTile(
            icon: Icons.add_business,
            color: const Color(0xFF34C759),
            title: tr('Добавить отдел'),
            trailing: InfoButton(tr('Отделы'),
                tr('Отдел — это часть компании со своим директором: например, исполнительный, продажи, склад, бухгалтерия. Директор отдела видит только своих людей, а ты — всех.')),
            onTap: () => _deptDialog(null),
          ),
          IosTile(
            icon: Icons.person_add,
            color: const Color(0xFF007AFF),
            title: tr('Пригласить человека'),
            trailing: InfoButton(tr('Приглашения'),
                tr('Впиши рабочую почту человека и выбери его роль. Когда он войдёт в Kimaro с этой почтой, увидит приглашение и сможет принять его. В каждом отделе сначала назначь директора, потом добавляй исполнителей.')),
            onTap: depts.isEmpty ? () => _snack(tr('Сначала добавь отдел.')) : () => _memberDialog(depts, null),
          ),
          IosTile(
            icon: Icons.event_seat,
            color: const Color(0xFFFF9500),
            title: tr('Места в подписке'),
            subtitle: tr('Директора: {0} из {1} · Исполнители: {2} из {3}',
                ['${used['directors'] ?? 0}', '${seats['directors'] ?? 0}', '${used['members'] ?? 0}', '${seats['members'] ?? 0}']),
            trailing: InfoButton(tr('Места'),
                tr('Каждому человеку в компании нужно своё место: директорам — место директора, исполнителям — место исполнителя. Не хватает мест — добавь их в подписке на сайте Kimaro.')),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
          ),
          IosTile(
            icon: Icons.swap_horiz,
            color: Colors.grey,
            title: tr('Передать роль главного'),
            subtitle: _me!['can_transfer'] == true
                ? null
                : tr('Можно с {0}', [_date(_me!['transfer_after'] as String?)]),
            onTap: _me!['can_transfer'] == true ? _transferDialog : null,
          ),
        ],
      ),
    ];
  }

  String _date(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  Future<void> _deptDialog(Map<String, dynamic>? dept) async {
    final name = TextEditingController(text: dept?['name'] as String? ?? '');
    var kind = dept?['kind'] as String? ?? 'exec';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(dept == null ? tr('Новый отдел') : tr('Отдел')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, maxLength: 60, autofocus: true, decoration: InputDecoration(labelText: tr('Название'))),
            DropdownButtonFormField<String>(
              initialValue: kind,
              decoration: InputDecoration(labelText: tr('Тип отдела')),
              items: [for (final k in kDeptKinds) DropdownMenuItem(value: k, child: Text(kindName(k)))],
              onChanged: (v) => set(() => kind = v ?? kind),
            ),
          ]),
          actions: [
            if (dept != null)
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx, false);
                  await _run('dept_delete', {'id': dept['id']}, ok: tr('Отдел удалён'));
                },
                child: Text(tr('Удалить'), style: const TextStyle(color: Colors.redAccent)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Сохранить'))),
          ],
        ),
      ),
    );
    if (ok == true) await _run('dept_save', {if (dept != null) 'id': dept['id'], 'name': name.text, 'kind': kind});
  }

  Future<void> _memberDialog(List<Map<String, dynamic>> depts, Map<String, dynamic>? person) async {
    final email = TextEditingController(text: person?['email'] as String? ?? '');
    final title = TextEditingController(text: person?['title'] as String? ?? '');
    var role = person?['role'] as String? ?? 'director';
    String? dept = person?['department_id'] as String? ?? (depts.isNotEmpty ? depts.first['id'] as String : null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(person == null ? tr('Пригласить') : tr('Сотрудник')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: email,
                enabled: person == null,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(labelText: tr('Почта')),
              ),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: InputDecoration(labelText: tr('Роль')),
                items: [for (final r in ['ceo', 'director', 'member']) DropdownMenuItem(value: r, child: Text(roleName(r)))],
                onChanged: (v) => set(() => role = v ?? role),
              ),
              if (role != 'ceo')
                DropdownButtonFormField<String>(
                  initialValue: dept,
                  decoration: InputDecoration(labelText: tr('Отдел')),
                  items: [for (final d in depts) DropdownMenuItem(value: d['id'] as String, child: Text(d['name'] as String))],
                  onChanged: (v) => set(() => dept = v),
                ),
              TextField(controller: title, maxLength: 60, decoration: InputDecoration(labelText: tr('Должность (необязательно)'))),
            ]),
          ),
          actions: [
            if (person != null && person['role'] != 'owner')
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx, false);
                  await _run('member_remove', {'id': person['id']}, ok: tr('Сотрудник убран'));
                },
                child: Text(tr('Убрать'), style: const TextStyle(color: Colors.redAccent)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(person == null ? tr('Пригласить') : tr('Сохранить'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final args = {'role': role, 'department_id': role == 'ceo' ? null : dept, 'title': title.text};
    if (person == null) {
      await _run('invite', {...args, 'email': email.text}, ok: tr('Приглашение отправлено'));
    } else {
      await _run('member_update', {...args, 'id': person['id']}, ok: tr('Сохранено'));
    }
  }

  Future<void> _transferDialog() async {
    final all = _panelKey.currentState?.people ?? const <Map<String, dynamic>>[];
    final candidates = all.where((p) => p['status'] == 'active' && p['role'] != 'owner').toList();
    if (candidates.isEmpty) {
      _snack(tr('Передать роль можно только тому, кто уже принял приглашение.'));
      return;
    }
    final pick = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Кому передать роль главного?')),
        children: [
          for (final p in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text('${(p['name'] as String).isEmpty ? p['email'] : p['name']} · ${roleName(p['role'] as String)}'),
            ),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Передать роль главного?')),
        content: Text(tr('Ты станешь генеральным директором. Создавать отделы и раздавать роли будет {0}.', [pick['email'] as String])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Передать'))),
        ],
      ),
    );
    if (sure == true) await _run('transfer', {'member_id': pick['id']}, ok: tr('Роль передана'));
  }

  // для BusinessPanel
  void editDept(Map<String, dynamic> d) => _deptDialog(d);
  void editPerson(Map<String, dynamic> p) {
    final depts = ((_me!['departments'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    _memberDialog(depts, p);
  }
}

/// Живая панель: обновляется сама каждые 15 секунд.
class BusinessPanel extends StatefulWidget {
  const BusinessPanel({super.key, this.departmentId, this.onChanged, this.owner = false, this.departments = const [], this.viewerRole = 'member'});
  final String? departmentId;
  final VoidCallback? onChanged;
  final bool owner;
  final List<Map<String, dynamic>> departments;
  final String viewerRole;
  @override
  State<BusinessPanel> createState() => _BusinessPanelState();
}

class _BusinessPanelState extends State<BusinessPanel> {
  Map<String, dynamic>? _data;
  Timer? _timer;
  List<Map<String, dynamic>> people = const [];

  @override
  void initState() {
    super.initState();
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    final d = await bizCall('panel', {if (widget.departmentId != null) 'department_id': widget.departmentId});
    if (!mounted || d['error'] != null && _data != null) return;
    setState(() {
      _data = d;
      people = ((d['all'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    });
  }

  _BusinessScreenState? get _screen => context.findAncestorStateOfType<_BusinessScreenState>();

  Widget _person(Map p, {bool lead = false}) {
    final name = (p['name'] as String?)?.isNotEmpty == true ? p['name'] as String : p['email'] as String;
    final invited = p['status'] == 'invited';
    final onShift = p['on_shift'] == true;
    final missing = !invited && p.containsKey('checked_today') && p['checked_today'] != true && p['role'] == 'member';
    final open = (p['tasks_open'] as int?) ?? 0, done = (p['tasks_done'] as int?) ?? 0;
    final sub = [
      if (lead) roleName(p['role'] as String),
      if ((p['title'] as String?)?.isNotEmpty == true) p['title'] as String,
      if (invited) tr('ждёт принятия приглашения'),
      if (onShift) tr('на смене с {0}', [fmtTime(p['since'] as String?)]) + (p['project'] != null ? ' · ${p['project']}' : ''),
      if (!onShift && (p['minutes_today'] as int? ?? 0) > 0) tr('сегодня {0}', [fmtMinutes(p['minutes_today'] as int)]),
      if (missing) tr('сегодня не отметился'),
      if (open + done > 0) tr('задачи: {0} из {1}', ['$done', '${open + done}']),
    ].join(' · ');
    final self = p['id'] == _screen?._me?['member_id'];
    final canOpen = !invited && !self && widget.viewerRole != 'member';
    return ListTile(
      leading: Stack(clipBehavior: Clip.none, children: [
        CircleAvatar(
          backgroundColor: invited ? Colors.grey.withValues(alpha: .25) : kAccent.withValues(alpha: .18),
          foregroundColor: invited ? Colors.grey : kAccent,
          child: Text(name.characters.first.toUpperCase()),
        ),
        if (!invited)
          PositionedDirectional(
            end: -1,
            bottom: -1,
            child: Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: onShift ? Colors.green.shade400 : missing ? Colors.redAccent : Colors.grey,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
              ),
            ),
          ),
      ]),
      title: Text(name),
      subtitle: sub.isEmpty ? null : Text(sub, style: missing ? const TextStyle(color: Colors.redAccent) : null),
      trailing: widget.owner && p['role'] != 'owner'
          ? IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _screen?.editPerson(Map<String, dynamic>.from(p)))
          : canOpen ? const Icon(Icons.chevron_right) : null,
      onTap: canOpen
          ? () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => TasksPage(memberId: p['id'] as String, name: name, canAssign: true, onShift: onShift),
              ))
          : null,
    );
  }

  Widget _title(Widget info) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 12, 0),
        child: Row(children: [
          Icon(Icons.circle, size: 10, color: Colors.green.shade400),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('Живая панель'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
          info,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    if (d['error'] != null) return Padding(padding: const EdgeInsets.all(24), child: Text(bizError(d['error'] as String)));
    final info = InfoButton(tr('Живая панель'),
        tr('Панель обновляется сама. Зелёная точка — человек на смене, красная — сегодня ещё не отметился. Нажми на человека, чтобы посмотреть его задачи и поставить новую.'));
    switch (d['view']) {
      case 'company':
        final leads = (d['leads'] as List).cast<Map>();
        final depts = (d['departments'] as List).cast<Map>();
        return Column(children: [
          _title(info),
          IosSection(header: tr('Руководство'), children: [for (final p in leads) _person(p, lead: true)]),
          IosSection(
            header: tr('Отделы'),
            footer: depts.isEmpty ? tr('Отделов пока нет. Добавь первый — например, «Исполнительный».') : null,
            children: [
              for (final dep in depts)
                ListTile(
                  leading: Icon(kindIcon(dep['kind'] as String), color: kAccent),
                  title: Text(dep['name'] as String),
                  subtitle: Text([
                    if (dep['director'] != null)
                      '${tr('Директор')}: ${((dep['director'] as Map)['name'] as String?)?.isNotEmpty == true ? (dep['director'] as Map)['name'] : (dep['director'] as Map)['email']}'
                    else
                      tr('Директор не назначен'),
                    tr('Людей: {0}', ['${dep['people']}']),
                    if ((dep['on_shift'] as int? ?? 0) > 0) tr('на смене: {0}', ['${dep['on_shift']}']),
                    if ((dep['missing'] as int? ?? 0) > 0) tr('не отметились: {0}', ['${dep['missing']}']),
                  ].join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (widget.owner)
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => _screen?.editDept(Map<String, dynamic>.from(dep)),
                      ),
                    const Icon(Icons.chevron_right),
                  ]),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => _DepartmentPage(dept: Map<String, dynamic>.from(dep)),
                  )),
                ),
            ],
          ),
        ]);
      case 'department':
        final dir = d['director'] as Map?;
        final ppl = (d['people'] as List).cast<Map>();
        return Column(children: [
          _title(info),
          IosSection(header: tr('Директор'), children: [
            if (dir != null) _person(dir) else ListTile(title: Text(tr('Директор не назначен'))),
          ]),
          IosSection(
            header: tr('Команда'),
            footer: ppl.isEmpty ? tr('В отделе пока нет исполнителей.') : null,
            children: [for (final p in ppl) _person(p)],
          ),
        ]);
      default:
        final dir = d['director'] as Map?;
        final dep = d['department'] as Map?;
        return IosSection(header: tr('Мой отдел'), children: [
          ListTile(
            leading: Icon(kindIcon((dep?['kind'] as String?) ?? 'other'), color: kAccent),
            title: Text((dep?['name'] as String?) ?? '—'),
            subtitle: dir == null ? null : Text('${tr('Директор')}: ${(dir['name'] as String?)?.isNotEmpty == true ? dir['name'] : dir['email']}'),
          ),
        ]);
    }
  }
}

/// Отдел изнутри — для главного и генерального (провалиться в отдел к людям директора)
class _DepartmentPage extends StatelessWidget {
  const _DepartmentPage({required this.dept});
  final Map<String, dynamic> dept;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(dept['name'] as String)),
        body: ListView(children: [BusinessPanel(departmentId: dept['id'] as String, viewerRole: 'ceo')]),
      );
}

