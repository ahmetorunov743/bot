import 'package:flutter/material.dart';

import 'visuals.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:google_fonts/google_fonts.dart';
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
  // Фирменная Kimaro: мягкий янтарь, без резких цветов (по умолчанию)
  KPalette('kimaro', 'Kimaro', Color(0xFFE8A86B), Color(0xFFB87442)),
  KPalette('orange', 'Оранжевая', Color(0xFFFF7A00), Color(0xFFFF4D2E)),
  KPalette('amber', 'Янтарная', Color(0xFFFFB300), Color(0xFFFF7A00)),
  KPalette('red', 'Красная', Color(0xFFFF453A), Color(0xFFFF2D55)),
  KPalette('pink', 'Розовая', Color(0xFFFF375F), Color(0xFFBF5AF2)),
  KPalette('purple', 'Фиолетовая', Color(0xFFBF5AF2), Color(0xFF5E5CE6)),
  KPalette('blue', 'Синяя', Color(0xFF0A84FF), Color(0xFF5E5CE6)),
  KPalette('teal', 'Бирюзовая', Color(0xFF30B0C7), Color(0xFF0A84FF)),
  KPalette('green', 'Зелёная', Color(0xFF30D158), Color(0xFF30B0C7)),
];

/// Выбранная палитра; по умолчанию фирменная Kimaro. Хранится на устройстве.
final palette = ValueNotifier<KPalette>(kPalettes.first);
const _paletteKey = 'palette';

Future<void> loadPalette() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    var v = prefs.getString(_paletteKey);
    // Старое значение по умолчанию (ярко-оранжевая) переводим на новую фирменную — один раз
    if (prefs.getBool('palette_v2') != true) {
      if (v == null || v == 'orange') v = 'kimaro';
      await prefs.setBool('palette_v2', true);
    }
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
/// Цвет текста/иконок поверх акцента: на светлых акцентах — тёмный, на тёмных — белый
Color get kOnAccent => kAccent.computeLuminance() > 0.35 ? const Color(0xFF1C130B) : Colors.white;
/// Тёмный тон акцента — подложки активных элементов (у Kimaro — тёмный янтарь #8C5A33)
Color get kAccentDeep => palette.value.id == 'kimaro' ? const Color(0xFF8C5A33) : Color.lerp(kAccent, Colors.black, 0.45)!;

// Базовые цвета дизайна Kimaro
const kBgDark = Color(0xFF0E0E10); // графит, не чистый чёрный
const kTextMain = Color(0xFFEDEDEF);
const kTextMuted = Color(0xFF8E8E93);
const kDanger = Color(0xFFF0736B); // только «Удалить» и «Выйти»
const kGlassFill = Color(0x9E17171C); // rgba(23,23,28,0.62)
const kGlassBorder = Color(0x1AFFFFFF); // белый 10%
const kHairline = Color(0x12FFFFFF); // разделители 7%

/// Плавные углы как в iOS (суперэллипс) — везде вместо обычных скруглений
OutlinedBorder smooth(double r, {BorderSide side = BorderSide.none}) =>
    RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(r), side: side);

/// Тема: системная (по умолчанию) / светлая / тёмная. Хранится локально на устройстве.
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

// ---------- Вид: шрифт и размер текста (раздел «Вид» в настройках) ----------
/// Шрифты на выбор (все с кириллицей). 'system' — встроенный Roboto.
const kFonts = <String, String>{
  'system': 'Системный',
  'Inter': 'Inter',
  'Manrope': 'Manrope',
  'Montserrat': 'Montserrat',
  'Nunito': 'Nunito',
  'Rubik': 'Rubik',
};
final fontChoice = ValueNotifier<String>('system');
final textScale = ValueNotifier<double>(1.0); // 0.85 … 1.3

Future<void> loadAppearance() async {
  try {
    final p = await SharedPreferences.getInstance();
    final f = p.getString('font');
    if (f != null && kFonts.containsKey(f)) fontChoice.value = f;
    final t = p.getDouble('text_scale');
    if (t != null) textScale.value = t.clamp(0.85, 1.3);
  } catch (_) {}
}

Future<void> setFont(String f) async {
  fontChoice.value = f;
  try {
    await (await SharedPreferences.getInstance()).setString('font', f);
  } catch (_) {}
}

Future<void> setTextScale(double v) async {
  textScale.value = v.clamp(0.85, 1.3);
  try {
    await (await SharedPreferences.getInstance()).setDouble('text_scale', textScale.value);
  } catch (_) {}
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? kBgDark : const Color(0xFFF2F2F7); // графит / как в iOS
  final surface = dark ? const Color(0xFF1A1A1F) : Colors.white;
  final text = dark ? kTextMain : const Color(0xFF1C1C1E);
  final muted = dark ? kTextMuted : const Color(0xFF6E6E73);
  final scheme = ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: b,
    primary: kAccent,
    onPrimary: kOnAccent,
    secondary: kAccentDeep,
    surface: surface,
    onSurface: text,
    error: kDanger,
  );
  final k = KColors(
    myBubble: dark ? kAccentDeep : kAccent,
    onMyBubble: dark ? kTextMain : kOnAccent,
    botBubble: dark ? const Color(0x14FFFFFF) : Colors.white,
    muted: muted,
    // Тёмная тема — «стекло»: полупрозрачные карточки поверх графита с тёплым свечением
    card: dark ? const Color(0x12FFFFFF) : surface,
  );
  final base = ThemeData(brightness: b, useMaterial3: true).textTheme.apply(bodyColor: text, displayColor: text);
  final font = fontChoice.value;
  final family = font == 'system' ? 'Roboto' : GoogleFonts.getFont(font).fontFamily;
  final textTheme = base.apply(fontFamily: family);
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: family,
    textTheme: textTheme,
    // Тёмная тема: фон экрана прозрачный — под ним GlassBackdrop (его кладёт переход между экранами)
    scaffoldBackgroundColor: dark ? Colors.transparent : bg,
    extensions: [k],
    splashFactory: NoSplash.splashFactory,
    iconTheme: IconThemeData(color: text),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? Colors.transparent : bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: text,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: dark ? const Color(0xF2121216) : bg,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(28))),
    ),
    // Диалоги и шторки рисуются стеклом (glass.dart); здесь — запасной вид
    dialogTheme: DialogThemeData(backgroundColor: dark ? kGlassFill : surface, surfaceTintColor: Colors.transparent, shape: smooth(28)),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? kGlassFill : surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(40))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? const Color(0xF017171C) : surface,
      surfaceTintColor: Colors.transparent,
      shape: smooth(28, side: dark ? const BorderSide(color: kGlassBorder) : BorderSide.none),
      textStyle: TextStyle(fontSize: 16, color: text),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xF0222228) : const Color(0xFF2C2C2E),
      contentTextStyle: const TextStyle(color: kTextMain, fontSize: 15),
      shape: smooth(20),
    ),
    listTileTheme: ListTileThemeData(shape: smooth(20), iconColor: muted),
    dividerTheme: DividerThemeData(color: dark ? kHairline : Colors.black12, thickness: 0.5, space: 0.5),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kAccentDeep : null),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kAccent : null),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.transparent : null),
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
      fillColor: dark ? const Color(0x14FFFFFF) : surface,
      hintStyle: TextStyle(color: muted),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: kAccent, shape: smooth(16)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: kAccent),
    // Главные кнопки: градиент от светлого янтаря к тёмному (сверху вниз)
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: kOnAccent,
        disabledBackgroundColor: dark ? const Color(0x1FFFFFFF) : Colors.black12,
        minimumSize: const Size.fromHeight(50),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ).copyWith(
        backgroundBuilder: (context, states, child) {
          if (states.contains(WidgetState.disabled)) return child ?? const SizedBox();
          return DecoratedBox(
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kAccent, kOrange]),
            ),
            child: child,
          );
        },
      ),
    ),
    // Второстепенные кнопки — стеклянные
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: dark ? const Color(0x12FFFFFF) : null,
        foregroundColor: text,
        side: BorderSide(color: dark ? const Color(0x2EFFFFFF) : Colors.black12),
        shape: const StadiumBorder(),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(shape: smooth(16))),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: kAccentDeep.withValues(alpha: dark ? 0.55 : 0.25),
        selectedForegroundColor: dark ? kAccent : text,
        side: BorderSide(color: dark ? const Color(0x24FFFFFF) : Colors.black12),
      ),
    ),
    cardTheme: CardThemeData(color: dark ? const Color(0x12FFFFFF) : surface, surfaceTintColor: Colors.transparent, elevation: 0, shape: smooth(20)),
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
      if (i < children.length - 1) items.add(const Padding(padding: EdgeInsets.only(left: 58), child: Divider()));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(header!.toUpperCase(), style: TextStyle(fontSize: 12.5, color: k.muted, letterSpacing: 0.3)),
          ),
        // Плавные углы как в iOS (суперэллипс), тонкая стеклянная обводка
        Container(
          decoration: ShapeDecoration(
            shape: smooth(20, side: Theme.of(context).brightness == Brightness.dark ? const BorderSide(color: kGlassBorder) : BorderSide.none),
          ),
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(20),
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
      title: Text(title, style: TextStyle(fontSize: 16, color: danger ? kDanger : null)),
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
