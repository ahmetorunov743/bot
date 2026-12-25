import 'package:flutter/material.dart';

import 'visuals.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:shared_preferences/shared_preferences.dart';

/// Цветовая тема (палитра). Акцент — только на главных элементах: отправка, «купить», активное.
class KPalette {
  const KPalette(this.id, this.name, this.accent, this.second);
  final String id;
  final String name; // ключ перевода
  final Color accent;
  final Color second; // второй цвет для градиентов
}

const kPalettes = <KPalette>[
  KPalette('orange', 'Оранжевая', Color(0xFFFF7A00), Color(0xFFFF4D2E)),
  KPalette('amber', 'Янтарная', Color(0xFFFFB300), Color(0xFFFF7A00)),
  KPalette('red', 'Красная', Color(0xFFFF453A), Color(0xFFFF2D55)),
  KPalette('pink', 'Розовая', Color(0xFFFF375F), Color(0xFFBF5AF2)),
  KPalette('purple', 'Фиолетовая', Color(0xFFBF5AF2), Color(0xFF5E5CE6)),
  KPalette('blue', 'Синяя', Color(0xFF0A84FF), Color(0xFF5E5CE6)),
  KPalette('teal', 'Бирюзовая', Color(0xFF30B0C7), Color(0xFF0A84FF)),
  KPalette('green', 'Зелёная', Color(0xFF30D158), Color(0xFF30B0C7)),
];

/// Выбранная палитра; по умолчанию ярко-оранжевая. Хранится на устройстве.
final palette = ValueNotifier<KPalette>(kPalettes.first);
const _paletteKey = 'palette';

Future<void> loadPalette() async {
  try {
    final v = (await SharedPreferences.getInstance()).getString(_paletteKey);
    palette.value = kPalettes.firstWhere((p) => p.id == v, orElse: () => kPalettes.first);
  } catch (_) {}
}

Future<void> setPalette(KPalette p) async {
  palette.value = p;
  try {
    await (await SharedPreferences.getInstance()).setString(_paletteKey, p.id);
  } catch (_) {}
}

Color get kAccent => palette.value.accent;
Color get kOrange => palette.value.second;
/// Цвет текста/иконок поверх акцента: на светлых акцентах — чёрный, на тёмных — белый
Color get kOnAccent => kAccent.computeLuminance() > 0.35 ? Colors.black : Colors.white;

/// Тема: системная / светлая / тёмная. Хранится локально на устройстве.
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
const _themeKey = 'theme_mode';

Future<void> loadThemeMode() async {
  try {
    final v = (await SharedPreferences.getInstance()).getString(_themeKey);
    themeMode.value = ThemeMode.values.firstWhere((m) => m.name == v, orElse: () => ThemeMode.system);
  } catch (_) {}
}

Future<void> setThemeMode(ThemeMode m) async {
  themeMode.value = m;
  try {
    await (await SharedPreferences.getInstance()).setString(_themeKey, m.name);
  } catch (_) {}
}

/// Цвета, которых нет в ColorScheme (пузыри, приглушённый текст)
class KColors extends ThemeExtension<KColors> {
  const KColors({required this.myBubble, required this.botBubble, required this.muted, required this.card, required this.onMyBubble});
  final Color myBubble, botBubble, muted, card, onMyBubble;

  static KColors of(BuildContext c) => Theme.of(c).extension<KColors>()!;

  @override
  KColors copyWith({Color? myBubble, Color? botBubble, Color? muted, Color? card, Color? onMyBubble}) => KColors(
        myBubble: myBubble ?? this.myBubble,
        botBubble: botBubble ?? this.botBubble,
        muted: muted ?? this.muted,
        card: card ?? this.card,
        onMyBubble: onMyBubble ?? this.onMyBubble,
      );

  @override
  KColors lerp(ThemeExtension<KColors>? other, double t) {
    if (other is! KColors) return this;
    return KColors(
      myBubble: Color.lerp(myBubble, other.myBubble, t)!,
      botBubble: Color.lerp(botBubble, other.botBubble, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      card: Color.lerp(card, other.card, t)!,
      onMyBubble: Color.lerp(onMyBubble, other.onMyBubble, t)!,
    );
  }
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7); // как в iOS
  final surface = dark ? const Color(0xFF1C1C1E) : Colors.white;
  final scheme = ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: b,
    primary: kAccent,
    onPrimary: kOnAccent,
    secondary: kOrange,
    surface: surface,
  );
  final k = KColors(
    myBubble: kAccent,
    onMyBubble: kOnAccent,
    botBubble: dark ? const Color(0xFF1C1C1E) : Colors.white,
    muted: dark ? Colors.white54 : Colors.black45,
    // Тёмная тема — «стекло»: полупрозрачные карточки поверх светящегося фона
    card: dark ? const Color(0x17FFFFFF) : surface,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: 'Roboto',
    // Тёмная тема: фон экрана прозрачный — под ним светящийся GlassBackdrop (его кладёт переход между экранами)
    scaffoldBackgroundColor: dark ? Colors.transparent : bg,
    extensions: [k],
    splashFactory: NoSplash.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? Colors.transparent : bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: dark ? Colors.white : Colors.black,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: dark ? const Color(0xFC0D0D0F) : bg, surfaceTintColor: Colors.transparent),
    dialogTheme: DialogThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent),
    dividerTheme: DividerThemeData(color: dark ? Colors.white12 : Colors.black12, thickness: 0.5, space: 0.5),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kAccent : null),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FastPageTransitionsBuilder(),
      TargetPlatform.linux: FastPageTransitionsBuilder(),
      TargetPlatform.windows: FastPageTransitionsBuilder(),
      TargetPlatform.macOS: FastPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0x1AFFFFFF) : surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: kAccent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: kAccent),
    // Тёмная тема: главные кнопки — белые «таблетки», второстепенные — стеклянные
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: dark ? Colors.white : kAccent,
        foregroundColor: dark ? const Color(0xFF0B0B0D) : kOnAccent,
        disabledBackgroundColor: dark ? const Color(0x33FFFFFF) : null,
        minimumSize: const Size.fromHeight(50),
        shape: dark ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: dark
        ? OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0x14FFFFFF),
              foregroundColor: Colors.white,
              side: const BorderSide(color: Color(0x38FFFFFF)),
              shape: const StadiumBorder(),
            ),
          )
        : null,
    cardTheme: dark ? const CardThemeData(color: Color(0x17FFFFFF), surfaceTintColor: Colors.transparent, elevation: 0) : null,
  );
}

/// Сгруппированная секция как в настройках iPhone
class IosSection extends StatelessWidget {
  const IosSection({super.key, this.header, this.footer, required this.children});
  final String? header;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i < children.length - 1) items.add(const Padding(padding: EdgeInsets.only(left: 54), child: Divider()));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(header!.toUpperCase(), style: TextStyle(fontSize: 12.5, color: k.muted, letterSpacing: 0.3)),
          ),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Theme.of(context).brightness == Brightness.dark ? Border.all(color: const Color(0x24FFFFFF)) : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Material(color: k.card, child: Column(children: items)),
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(footer!, style: TextStyle(fontSize: 12.5, color: k.muted)),
          ),
      ]),
    );
  }
}

class IosTile extends StatelessWidget {
  const IosTile({super.key, required this.icon, required this.color, required this.title, this.trailing, this.onTap, this.subtitle, this.danger = false});
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      minLeadingWidth: 0,
      leading: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
        child: Icon(icon, size: 18, color: Colors.white),
      ),
      title: Text(title, style: TextStyle(fontSize: 16, color: danger ? Colors.redAccent : null)),
      subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: KColors.of(context).muted)),
      trailing: trailing ?? (onTap != null ? Icon(Icons.chevron_right, color: KColors.of(context).muted) : null),
    );
  }
}


/// Быстрый переход между экранами: новый экран почти сразу на месте,
/// лёгкий сдвиг и проявление (основное движение — за первые ~120 мс).
class FastPageTransitionsBuilder extends PageTransitionsBuilder {
  const FastPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    // Тёмная тема: у каждого экрана свой непрозрачный светящийся фон — экраны не просвечивают друг сквозь друга
    final page = Theme.of(context).brightness == Brightness.dark
        ? Stack(children: [const Positioned.fill(child: GlassBackdrop()), child])
        : child;
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
        child: page,
      ),
    );
  }
}
