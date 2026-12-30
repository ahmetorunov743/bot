import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'icons.dart';

import 'i18n.dart';
import 'theme.dart';

/// Раздел «Вид»: тема, палитры, шрифт и размер текста — всё оформление в одном месте.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Вид'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: ListView(padding: const EdgeInsets.only(top: 8, bottom: 32), children: [
        const _Preview(),
        IosSection(
          header: tr('Тема'),
          footer: tr('«Системная» — как на телефоне: включён ночной режим — Kimaro тоже тёмный.'),
          children: const [_ThemePicker()],
        ),
        IosSection(header: tr('Палитра'), children: const [_PalettePicker()]),
        IosSection(header: tr('Шрифт'), children: const [_FontPicker()]),
        IosSection(header: tr('Размер текста'), children: const [_SizePicker()]),
      ]),
    );
  }
}

/// Живое превью: как выглядит чат с выбранными настройками
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    Widget bubble(String t, {required bool me}) => Align(
          alignment: me ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 280),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: ShapeDecoration(color: me ? k.myBubble : k.botBubble, shape: smooth(26)),
            child: Text(t, style: TextStyle(fontSize: 15.5, color: me ? k.onMyBubble : null)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: ShapeDecoration(color: k.card, shape: smooth(24, side: const BorderSide(color: kGlassBorder))),
        child: Column(children: [
          bubble(tr('Привет! Как тебе новый вид?'), me: false),
          bubble(tr('Огонь, так намного приятнее'), me: true),
        ]),
      ),
    );
  }
}

class _ThemePicker extends StatelessWidget {
  const _ThemePicker();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, __) => Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: ThemeMode.system, label: Text(tr('Системная')), icon: const Icon(PhosphorIconsRegular.deviceMobile)),
              ButtonSegment(value: ThemeMode.light, label: Text(tr('Светлая')), icon: const Icon(PhosphorIconsRegular.sun)),
              ButtonSegment(value: ThemeMode.dark, label: Text(tr('Тёмная')), icon: const Icon(PhosphorIconsRegular.moon)),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setThemeMode(s.first),
          ),
        ),
      ),
    );
  }
}

/// Все палитры: кружки, выбранный — с галочкой
class _PalettePicker extends StatelessWidget {
  const _PalettePicker();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<KPalette>(
      valueListenable: palette,
      builder: (_, cur, __) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Цвет: {0}', [tr(cur.name)]), style: TextStyle(color: KColors.of(context).muted, fontSize: 13)),
          const SizedBox(height: 12),
          Wrap(spacing: 14, runSpacing: 14, children: [
            for (final p in kPalettes)
              Semantics(
                button: true,
                selected: p.id == cur.id,
                label: tr(p.name),
                child: GestureDetector(
                  onTap: () => setPalette(p),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [p.accent, p.second], begin: Alignment.topCenter, end: Alignment.bottomCenter),
                      border: Border.all(color: p.id == cur.id ? Theme.of(context).colorScheme.onSurface : Colors.transparent, width: 2.5),
                    ),
                    child: p.id == cur.id
                        ? Icon(PhosphorIconsRegular.check, size: 20, color: p.accent.computeLuminance() > 0.35 ? Colors.black : Colors.white)
                        : null,
                  ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _FontPicker extends StatelessWidget {
  const _FontPicker();

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return ValueListenableBuilder<String>(
      valueListenable: fontChoice,
      builder: (_, cur, __) => Column(children: [
        for (final e in kFonts.entries) ...[
          if (e.key != kFonts.keys.first) const Padding(padding: EdgeInsets.only(left: 16), child: Divider()),
          ListTile(
            onTap: () => setFont(e.key),
            title: Text(
              e.key == 'system' ? tr(e.value) : e.value,
              style: e.key == 'system' ? const TextStyle(fontSize: 16.5) : GoogleFonts.getFont(e.key, fontSize: 16.5),
            ),
            subtitle: Text('Аа Bb 123', style: e.key == 'system' ? TextStyle(color: k.muted) : GoogleFonts.getFont(e.key, color: k.muted)),
            trailing: cur == e.key ? Icon(PhosphorIconsRegular.check, color: kAccent) : null,
          ),
        ],
      ]),
    );
  }
}

class _SizePicker extends StatelessWidget {
  const _SizePicker();

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return ValueListenableBuilder<double>(
      valueListenable: textScale,
      builder: (_, v, __) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Column(children: [
          Row(children: [
            Text('A', style: TextStyle(fontSize: 13, color: k.muted)),
            Expanded(
              child: Slider(
                value: v,
                min: 0.85,
                max: 1.3,
                divisions: 9,
                activeColor: kAccent,
                inactiveColor: kAccentDeep.withValues(alpha: 0.35),
                label: '${(v * 100).round()}%',
                onChanged: setTextScale,
              ),
            ),
            Text('A', style: TextStyle(fontSize: 22, color: k.muted)),
          ]),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text('${(v * 100).round()}%', style: TextStyle(color: k.muted, fontSize: 13)),
            if (v != 1.0) TextButton(onPressed: () => setTextScale(1.0), child: Text(tr('Сбросить'))),
          ]),
        ]),
      ),
    );
  }
}
