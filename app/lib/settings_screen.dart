import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'legal.dart';
import 'main.dart';
import 'plugins_screen.dart';
import 'subscription_screen.dart';
import 'support.dart';
import 'theme.dart';
import 'visuals.dart';

/// Возвращает true, если переписку стёрли (чату надо перезагрузиться).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _name = TextEditingController();
  bool _mat = true;
  bool _loaded = false;
  bool _cleared = false;

  User get _user => supa.auth.currentUser!;

  @override
  void initState() {
    super.initState();
    supa.from('profiles').select('name, mat').eq('id', _user.id).maybeSingle().then((p) {
      if (!mounted) return;
      setState(() {
        _name.text = (p?['name'] as String?) ?? '';
        _mat = (p?['mat'] as bool?) ?? true;
        _loaded = true;
      });
    }).catchError((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _saveName() async {
    final n = OnboardingScreenCleaner.clean(_name.text);
    if (n.isEmpty) return;
    try {
      await supa.from('profiles').update({'name': n}).eq('id', _user.id);
      _snack('Сохранил 👌');
    } catch (_) {
      _snack('Не сохранилось');
    }
  }

  Future<void> _setMat(bool v) async {
    setState(() => _mat = v);
    try {
      await supa.from('profiles').update({'mat': v}).eq('id', _user.id);
    } catch (_) {
      setState(() => _mat = !v);
      _snack('Не сохранилось');
    }
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes, style: const TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clear() async {
    if (!await _confirm('Стереть переписку?', 'Все чаты и сообщения удалятся насовсем.', 'Стереть')) return;
    try {
      await supa.from('conversations').delete().eq('user_id', _user.id); // сообщения удалятся каскадом
      _cleared = true;
      _snack('Переписка стёрта');
    } catch (_) {
      _snack('Не получилось, попробуй ещё раз');
    }
  }

  Future<void> _logout() async {
    if (!await _confirm('Выйти из аккаунта?', 'Переписка останется в аккаунте — зайдёшь снова и всё будет на месте.', 'Выйти')) return;
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await supa.auth.signOut();
  }

  Future<void> _deleteAccount() async {
    if (!await _confirm('Удалить аккаунт?',
        'Удалится аккаунт, все чаты, заметки Кореша о тебе и подключённые плагины. Это нельзя отменить.', 'Удалить навсегда')) {
      return;
    }
    try {
      await supa.functions.invoke('account', body: {'action': 'delete'});
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      await supa.auth.signOut();
    } catch (_) {
      _snack('Не получилось удалить. Попробуй позже.');
    }
  }

  Widget _themePicker() {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, __) => Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('Системная'), icon: Icon(Icons.brightness_auto_outlined)),
              ButtonSegment(value: ThemeMode.light, label: Text('Светлая'), icon: Icon(Icons.light_mode_outlined)),
              ButtonSegment(value: ThemeMode.dark, label: Text('Тёмная'), icon: Icon(Icons.dark_mode_outlined)),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setThemeMode(s.first),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_cleared);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Настройки', style: TextStyle(fontWeight: FontWeight.w600)),
          leading: IconButton(icon: const Icon(Icons.arrow_back_ios_new), onPressed: () => Navigator.of(context).pop(_cleared)),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.only(top: 8), children: [
                IosSection(header: 'Профиль', children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: kAccent,
                      foregroundColor: Colors.black,
                      child: Text(_name.text.isEmpty ? '🤙' : _name.text.characters.first.toUpperCase()),
                    ),
                    title: TextField(
                      controller: _name,
                      maxLength: 40,
                      decoration: const InputDecoration(
                          hintText: 'Как тебя звать', counterText: '', filled: false, isDense: true, contentPadding: EdgeInsets.zero),
                      onSubmitted: (_) => _saveName(),
                    ),
                    subtitle: Text(_user.email ?? '', style: TextStyle(color: k.muted)),
                    trailing: TextButton(onPressed: _saveName, child: const Text('Сохранить')),
                  ),
                ]),
                IosSection(header: 'Подписка', children: [
                  IosTile(
                    icon: Icons.workspace_premium,
                    color: kAccent,
                    title: 'Подписка: Free, Plus, Pro',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
                  ),
                ]),
                IosSection(header: 'Общение', children: [
                  SwitchListTile(
                    value: _mat,
                    onChanged: _setMat,
                    secondary: _icon(Icons.local_fire_department, kOrange),
                    title: const Text('Можно с матом'),
                  ),
                  IosTile(
                    icon: Icons.extension,
                    color: const Color(0xFF5856D6),
                    title: 'Плагины',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PluginsScreen())),
                  ),
                ]),
                IosSection(header: 'Оформление', children: [_themePicker()]),
                IosSection(header: 'Помощь', children: [
                  IosTile(icon: Icons.support_agent, color: const Color(0xFF30B0C7), title: 'Техподдержка',
                      onTap: () => showSupportSheet(context)),
                ]),
                IosSection(header: 'Документы', children: [
                  IosTile(icon: Icons.privacy_tip, color: const Color(0xFF34C759), title: 'Политика конфиденциальности',
                      onTap: () => openLegal(context, LegalDoc.privacy)),
                  IosTile(icon: Icons.description, color: const Color(0xFF007AFF), title: 'Условия использования',
                      onTap: () => openLegal(context, LegalDoc.terms)),
                  IosTile(icon: Icons.business, color: const Color(0xFF16223D), title: 'О компании',
                      onTap: () => openLegal(context, LegalDoc.about)),
                ]),
                IosSection(header: 'Данные', children: [
                  IosTile(icon: Icons.delete_sweep, color: Colors.orange, title: 'Стереть переписку', onTap: _clear),
                  IosTile(icon: Icons.logout, color: Colors.grey, title: 'Выйти из аккаунта', onTap: _logout),
                  IosTile(icon: Icons.person_remove, color: Colors.redAccent, title: 'Удалить аккаунт', danger: true, onTap: _deleteAccount),
                ]),
                const SizedBox(height: 8),
                Center(
                  child: Column(children: [
                    const OrvenaLogo(size: 26),
                    const SizedBox(height: 8),
                    Text('Кореш с района', style: TextStyle(color: k.muted, fontWeight: FontWeight.w600)),
                    Text('$appChannel-версия $appVersion', style: TextStyle(color: k.muted, fontSize: 13)),
                    Text('© 2026 Orvena Digital', style: TextStyle(color: k.muted, fontSize: 12)),
                    const SizedBox(height: 32),
                  ]),
                ),
              ]),
      ),
    );
  }

  Widget _icon(IconData i, Color c) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(7)),
        child: Icon(i, size: 18, color: Colors.white),
      );
}

/// Та же чистка имени, что и при знакомстве
class OnboardingScreenCleaner {
  static String clean(String s) => s.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim().characters.take(40).toString();
}
