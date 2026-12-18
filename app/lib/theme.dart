import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:shared_preferences/shared_preferences.dart';

// Палитра в тон логотипу: янтарь + оранжевый Orvena
const kAccent = Color(0xFFFFB300);
const kOrange = Color(0xFFFF5A36);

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
    onPrimary: Colors.black,
    secondary: kOrange,
    surface: surface,
  );
  final k = KColors(
    myBubble: kAccent,
    onMyBubble: Colors.black,
    botBubble: dark ? const Color(0xFF1C1C1E) : Colors.white,
    muted: dark ? Colors.white54 : Colors.black45,
    card: surface,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: bg,
    extensions: [k],
    splashFactory: NoSplash.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: dark ? Colors.white : Colors.black,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: bg, surfaceTintColor: Colors.transparent),
    dividerTheme: DividerThemeData(color: dark ? Colors.white12 : Colors.black12, thickness: 0.5, space: 0.5),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kAccent : null),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FastPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kAccent,
        foregroundColor: Colors.black,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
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
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Material(color: k.card, child: Column(children: items)),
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
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
        child: child,
      ),
    );
  }
}
