import 'package:flutter/material.dart';
import 'icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_screen.dart';
import 'appearance_screen.dart';
import 'glass.dart';
import 'i18n.dart';
import 'plugins_screen.dart';
import 'subscription_screen.dart';
import 'support.dart';
import 'theme.dart';

/// Шторка аккаунта (стекло, радиус 40): ручка, аватар с инициалом, имя, тариф, пункты-карточки со стрелкой ›.
Future<void> showAccountSheet(BuildContext context, {required String name, required Future<void> Function() onSettings}) {
  final nav = Navigator.of(context);
  void push(Widget w) => nav.push(MaterialPageRoute(builder: (_) => w));
  return showGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _AccountSheet(
      name: name,
      onSettings: () {
        Navigator.of(ctx).pop();
        onSettings();
      },
      onOpen: (w) {
        Navigator.of(ctx).pop();
        push(w);
      },
      onSupport: () {
        Navigator.of(ctx).pop();
        showSupportSheet(context);
      },
      onLogout: () async {
        Navigator.of(ctx).pop();
        final ok = await showDialog<bool>(
          context: context,
          builder: (d) => GlassDialog(
            title: Text(tr('Выйти из аккаунта?')),
            content: Text(tr('Переписка останется в аккаунте — зайдёшь снова и всё будет на месте.')),
            actions: [
              TextButton(onPressed: () => Navigator.of(d).pop(false), child: Text(tr('Отмена'))),
              TextButton(onPressed: () => Navigator.of(d).pop(true), child: Text(tr('Выйти'), style: const TextStyle(color: kDanger))),
            ],
          ),
        );
        if (ok == true) await Supabase.instance.client.auth.signOut();
      },
    ),
  );
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet({required this.name, required this.onSettings, required this.onOpen, required this.onSupport, required this.onLogout});
  final String name;
  final VoidCallback onSettings, onSupport, onLogout;
  final ValueChanged<Widget> onOpen;

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  String? _plan;

  @override
  void initState() {
    super.initState();
    _loadPlan();
  }

  Future<void> _loadPlan() async {
    try {
      final supa = Supabase.instance.client;
      final uid = supa.auth.currentUser?.id;
      if (uid == null) return;
      final p = await supa.from('profiles').select('plan').eq('id', uid).maybeSingle();
      final plan = (p?['plan'] as String?) ?? 'free';
      if (mounted) setState(() => _plan = plan);
    } catch (_) {
      if (mounted) setState(() => _plan = 'free');
    }
  }

  String _planLabel(String p) => switch (p) {
        'plus' => 'Plus',
        'pro' => 'Pro',
        'business' || 'biz' => tr('Бизнес'),
        _ => 'Free',
      };

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    final name = widget.name.isEmpty ? tr('Профиль') : widget.name;
    final initial = widget.name.isEmpty ? '🤙' : widget.name.characters.first.toUpperCase();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Шапка: аватар, имя, тариф
        Row(children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kAccent, kOrange]),
            ),
            child: Text(initial, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: kOnAccent)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.muted, fontSize: 13.5)),
            ]),
          ),
          if (_plan != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: ShapeDecoration(color: kAccentDeep.withValues(alpha: 0.30), shape: const StadiumBorder()),
              child: Text(_planLabel(_plan!), style: TextStyle(color: kAccent, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
        ]),
        const SizedBox(height: 18),
        _Group(children: [
          _Item(PhosphorIconsRegular.gear, tr('Настройки'), widget.onSettings),
          _Item(PhosphorIconsRegular.paintBrush, tr('Вид'), () => widget.onOpen(const AppearanceScreen())),
          _Item(PhosphorIconsRegular.crown, tr('Подписка'), () => widget.onOpen(const SubscriptionScreen())),
          _Item(PhosphorIconsRegular.puzzlePiece, tr('Плагины'), () => widget.onOpen(const PluginsScreen())),
        ]),
        // Только для владельца: права проверяет сервер
        FutureBuilder<bool>(
          future: isAdmin(),
          builder: (_, snap) => snap.data == true
              ? Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _Group(children: [
                    _Item(Icons.admin_panel_settings_outlined, tr('Админ'), () => widget.onOpen(const AdminScreen())),
                  ]),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 12),
        _Group(children: [
          _Item(PhosphorIconsRegular.lifebuoy, tr('Техподдержка'), widget.onSupport),
        ]),
        const SizedBox(height: 12),
        _Group(children: [
          _Item(PhosphorIconsRegular.signOut, tr('Выйти'), widget.onLogout, danger: true),
        ]),
      ]),
    );
  }
}

/// Группа пунктов-карточек, разделённых тонкими линиями (7%)
class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(20),
      child: Material(
        color: dark ? const Color(0x0FFFFFFF) : Colors.white.withValues(alpha: 0.7),
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 0.6, indent: 54, color: kHairline),
            children[i],
          ],
        ]),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item(this.icon, this.label, this.onTap, {this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final color = danger ? kDanger : Theme.of(context).colorScheme.onSurface;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(children: [
          Icon(icon, size: 22, color: danger ? kDanger : k.muted),
          const SizedBox(width: 16),
          Expanded(child: Text(label, style: TextStyle(fontSize: 16.5, color: color))),
          if (!danger) Text('›', style: TextStyle(fontSize: 22, color: k.muted, height: 1)),
        ]),
      ),
    );
  }
}
