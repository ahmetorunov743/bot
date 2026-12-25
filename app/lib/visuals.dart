import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';

/// Непрерывные часы для анимаций: время просто идёт вперёд, без «конца цикла» —
/// поэтому ничего не дёргается и не начинается заново.
/// Часы общие на всё приложение: при смене экрана кружок продолжает с того же места.
final Stopwatch _appClock = Stopwatch()..start();

mixin _Clock<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
  final ValueNotifier<double> seconds = ValueNotifier(_appClock.elapsedMicroseconds / 1e6);
  late final Ticker _ticker = createTicker((_) => seconds.value = _appClock.elapsedMicroseconds / 1e6)..start();

  @override
  void initState() {
    super.initState();
    _ticker; // запускаем
  }

  @override
  void dispose() {
    _ticker.dispose();
    seconds.dispose();
    super.dispose();
  }
}

/// Северное сияние в оранжево-янтарных тонах: мягкие ленты света, плавно плывут.
class Aurora extends StatefulWidget {
  const Aurora({super.key, this.intensity = 1});
  final double intensity;

  @override
  State<Aurora> createState() => _AuroraState();
}

class _AuroraState extends State<Aurora> with SingleTickerProviderStateMixin, _Clock {

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: seconds,
          builder: (_, __) => CustomPaint(
            painter: _AuroraPainter(seconds.value * 2 * math.pi / 18, dark, widget.intensity),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.t, this.dark, this.k);
  final double t;
  final bool dark;
  final double k;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final a = dark ? 1.0 : 0.55;
    final bands = <(Color, double, double, double)>[
      // цвет, высота ленты, фаза, скорость
      (kOrange, 0.30, 0.0, 1.0),
      (kAccent, 0.38, 1.7, 0.8),
      (const Color(0xFFFF8A3D), 0.46, 3.1, 1.2),
      (const Color(0xFFFFD36B), 0.24, 4.4, 0.6),
    ];
    for (final (color, y0, phase, speed) in bands) {
      final path = Path();
      const steps = 40;
      final top = <Offset>[];
      for (var i = 0; i <= steps; i++) {
        final x = w * i / steps;
        final u = i / steps;
        final y = h * y0 +
            math.sin(u * 3.2 + t * speed + phase) * h * 0.06 +
            math.sin(u * 7.1 - t * speed * 1.3 + phase) * h * 0.025;
        top.add(Offset(x, y));
      }
      path.moveTo(0, top.first.dy);
      for (final p in top) {
        path.lineTo(p.dx, p.dy);
      }
      final thick = h * (0.16 + 0.05 * math.sin(t * speed + phase));
      for (var i = top.length - 1; i >= 0; i--) {
        path.lineTo(top[i].dx, top[i].dy + thick);
      }
      path.close();
      final paint = Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, h * y0 - thick * 0.2),
          Offset(0, h * y0 + thick * 1.2),
          [
            color.withValues(alpha: 0),
            color.withValues(alpha: 0.55 * a * k),
            color.withValues(alpha: 0.18 * a * k),
            color.withValues(alpha: 0),
          ],
          const [0, 0.35, 0.7, 1],
        )
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 38);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => old.t != t || old.dark != dark || old.k != k;
}

/// Сияние снизу экрана, пока Кореш отвечает (как у голосовых ассистентов):
/// мягкие янтарные пятна света «гуляют» вдоль нижнего края. Появляется и гаснет плавно.
class AuroraGlow extends StatefulWidget {
  const AuroraGlow({super.key, required this.active, this.height = 240});
  final bool active;
  final double height;

  @override
  State<AuroraGlow> createState() => _AuroraGlowState();
}

class _AuroraGlowState extends State<AuroraGlow> with SingleTickerProviderStateMixin, _Clock {
  late bool _shown = widget.active; // рисуем, пока виден (и пока гаснет)

  @override
  void didUpdateWidget(AuroraGlow old) {
    super.didUpdateWidget(old);
    if (widget.active) _shown = true;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.active ? 1 : 0,
        duration: Duration(milliseconds: widget.active ? 450 : 700),
        curve: Curves.easeOut,
        onEnd: () {
          if (!widget.active && mounted) setState(() => _shown = false);
        },
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: _shown
              ? RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: seconds,
                    builder: (_, __) => CustomPaint(painter: _GlowPainter(seconds.value, dark)),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.t, this.dark);
  final double t;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final a = dark ? 1.0 : 0.7;
    final blobs = <(Color, double, double, double)>[
      // цвет, скорость, фаза, размер
      (kOrange, 0.55, 0.0, 0.75),
      (kAccent, 0.40, 2.1, 0.9),
      (const Color(0xFFFF4F8B), 0.65, 4.0, 0.6),
      (const Color(0xFFFFD36B), 0.33, 5.3, 0.7),
    ];
    for (final (color, speed, phase, r) in blobs) {
      final x = w * (0.5 + 0.42 * math.sin(t * speed + phase));
      final y = h * (0.98 - 0.12 * (0.5 + 0.5 * math.sin(t * speed * 1.7 + phase * 2)));
      final rad = w * r * (0.85 + 0.15 * math.sin(t * 1.3 + phase));
      final paint = Paint()
        ..shader = ui.Gradient.radial(Offset(x, y), rad, [
          color.withValues(alpha: 0.55 * a),
          color.withValues(alpha: 0.18 * a),
          color.withValues(alpha: 0),
        ], const [0, 0.45, 1])
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver;
      canvas.save();
      canvas.scale(1, 0.55); // приплюснутые пятна — свет стелется по низу
      canvas.translate(0, h / 0.55 - h);
      canvas.drawCircle(Offset(x, y), rad, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.t != t || old.dark != dark;
}

/// Новогоднее оформление шара: включается само и само выключается 22 января.
bool get festiveNow {
  final n = DateTime.now();
  return n.isAfter(DateTime(2026, 12, 1)) && n.isBefore(DateTime(2027, 1, 22));
}

/// Логотип Кореша: янтарное ядро и кольца, крутятся (как на загрузке сайта).
class KoreshOrb extends StatefulWidget {
  const KoreshOrb({super.key, this.size = 96, this.bg});
  final double size;
  final Color? bg; // цвет фона под кольцами (по умолчанию — фон экрана)

  @override
  State<KoreshOrb> createState() => _KoreshOrbState();
}

class _KoreshOrbState extends State<KoreshOrb> with SingleTickerProviderStateMixin, _Clock {

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s,
      height: s,
      child: AnimatedBuilder(
        animation: seconds,
        builder: (_, __) {
          final v = seconds.value / 2.4; // оборотов с момента появления — растёт бесконечно
          final breathe = 0.92 + 0.08 * math.sin(v * 2 * math.pi);
          final xmas = festiveNow;
          return Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
            Transform.rotate(angle: v * 2 * math.pi, child: _ring(s, 3)),
            Transform.rotate(angle: -v * 2 * math.pi * 0.65, child: _ring(s * 0.78, 2, opacity: 0.6)),
            Transform.scale(
              scale: breathe,
              child: Container(
                width: s * 0.46,
                height: s * 0.46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-0.3, -0.4),
                    colors: [Color.lerp(kAccent, Colors.white, 0.45)!, kAccent, Color.lerp(kAccent, Colors.black, 0.35)!],
                    stops: const [0, 0.45, 1],
                  ),
                  boxShadow: [BoxShadow(color: kAccent.withValues(alpha: 0.55), blurRadius: s * 0.35)],
                ),
                // Новогодний шар — Дед Мороз: шапка, борода, щёчки
                child: xmas ? CustomPaint(painter: _SantaPainter()) : null,
              ),
            ),
            if (xmas)
              IgnorePointer(child: CustomPaint(size: Size.square(s), painter: _XmasPainter(seconds.value))),
          ]);
        },
      ),
    );
  }

  Widget _ring(double d, double w, {double opacity = 1}) => Opacity(
        opacity: opacity,
        child: Container(
          width: d,
          height: d,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: SweepGradient(colors: [Colors.transparent, Colors.transparent, kAccent, kOrange], stops: [0, 0.4, 0.75, 1]),
          ),
          child: Padding(
            padding: EdgeInsets.all(w),
            child: Container(decoration: BoxDecoration(shape: BoxShape.circle, color: widget.bg ?? _solidBg(context))),
          ),
        ),
      );
}

/// Цвет «дырки» внутри колец шара: фон экрана, а если он прозрачный (стеклянная тема) — почти чёрный
Color _solidBg(BuildContext context) {
  final c = Theme.of(context).scaffoldBackgroundColor;
  return c.a < 1 ? const Color(0xFF060607) : c;
}

/// Лого Orvena Digital (четыре плитки), рисуем сами — без внешних картинок.
class OrvenaLogo extends StatelessWidget {
  const OrvenaLogo({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _OrvenaPainter());
}

class _OrvenaPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(14 * s)), Paint()..color = const Color(0xFF16223D));
    void tile(double x, double y, Color c) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x * s, y * s, 15 * s, 15 * s), Radius.circular(3 * s)), Paint()..color = c);
    const ink = Color(0xFFFAF8F2);
    tile(14, 14, ink);
    tile(35, 14, ink);
    tile(14, 35, ink);
    tile(35, 35, kOrange);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}


/// Лицо Деда Мороза на ядре шара (рисуется в квадрате ядра).
class _SantaPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.width, cx = c / 2, cy = c / 2;
    final white = Paint()..color = const Color(0xFFFDFDFD);
    final shade = Paint()..color = const Color(0xFFDCE3EA);
    // Щёчки и глазки
    final cheek = Paint()..color = const Color(0xFFFF6B6B).withValues(alpha: 0.55);
    canvas.drawCircle(Offset(cx - 0.25 * c, cy + 0.02 * c), 0.08 * c, cheek);
    canvas.drawCircle(Offset(cx + 0.25 * c, cy + 0.02 * c), 0.08 * c, cheek);
    final eye = Paint()..color = const Color(0xFF2A1406);
    canvas.drawCircle(Offset(cx - 0.15 * c, cy - 0.08 * c), 0.035 * c, eye);
    canvas.drawCircle(Offset(cx + 0.15 * c, cy - 0.08 * c), 0.035 * c, eye);
    // Борода — пушистое облако снизу
    for (var i = 0; i <= 8; i++) {
      final a = math.pi * (0.05 + 0.9 * i / 8);
      final r = 0.34 * c + (i.isEven ? 0.04 * c : 0);
      canvas.drawCircle(Offset(cx + math.cos(a) * r, cy + 0.06 * c + math.sin(a) * r * 0.95), 0.13 * c, shade);
    }
    for (var i = 0; i <= 8; i++) {
      final a = math.pi * (0.05 + 0.9 * i / 8);
      final r = 0.32 * c + (i.isEven ? 0.04 * c : 0);
      canvas.drawCircle(Offset(cx + math.cos(a) * r, cy + 0.04 * c + math.sin(a) * r * 0.95), 0.12 * c, white);
    }
    canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy + 0.28 * c), width: 0.6 * c, height: 0.4 * c), white);
    // Усы
    canvas.drawOval(Rect.fromCenter(center: Offset(cx - 0.11 * c, cy + 0.12 * c), width: 0.24 * c, height: 0.12 * c), white);
    canvas.drawOval(Rect.fromCenter(center: Offset(cx + 0.11 * c, cy + 0.12 * c), width: 0.24 * c, height: 0.12 * c), white);
    canvas.drawCircle(Offset(cx, cy + 0.06 * c), 0.055 * c, Paint()..color = const Color(0xFFFF8A80));

    // Шапка: красный колпак, свисает вправо
    canvas.save();
    canvas.translate(cx, cy - 0.3 * c);
    canvas.rotate(-0.12);
    final cap = Path()
      ..moveTo(-0.5 * c, 0.02 * c)
      ..cubicTo(-0.42 * c, -0.62 * c, 0.3 * c, -0.82 * c, 0.64 * c, -0.2 * c)
      ..cubicTo(0.42 * c, -0.4 * c, 0.36 * c, -0.2 * c, 0.5 * c, 0.02 * c)
      ..close();
    canvas.drawPath(
      cap,
      Paint()
        ..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFF4D4D), Color(0xFFC1121F), Color(0xFF7A0A12)])
            .createShader(Rect.fromLTWH(-0.5 * c, -0.8 * c, 1.2 * c, 0.85 * c)),
    );
    // Помпон
    canvas.drawCircle(Offset(0.65 * c, -0.17 * c), 0.13 * c, shade);
    canvas.drawCircle(Offset(0.64 * c, -0.185 * c), 0.115 * c, white);
    // Меховой отворот
    final brim = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, 0.02 * c), width: 1.12 * c, height: 0.22 * c), Radius.circular(0.11 * c));
    canvas.drawRRect(brim.shift(Offset(0, 0.02 * c)), shade);
    canvas.drawRRect(brim, white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Снег на кольцах, мигающая гирлянда и падающие снежинки вокруг шара.
class _XmasPainter extends CustomPainter {
  _XmasPainter(this.t);
  final double t;

  static const _bulbs = [Color(0xFFFF3B3B), Color(0xFF3DDC84), Color(0xFFFFD54F), Color(0xFF4FC3F7), Color(0xFFFF80AB)];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width, ctr = Offset(s / 2, s / 2), R = s / 2;

    // Падающий снег
    final rnd = math.Random(7);
    for (var i = 0; i < 26; i++) {
      final x0 = rnd.nextDouble(), sp = 0.08 + rnd.nextDouble() * 0.1, ph = rnd.nextDouble(), r = 0.008 + rnd.nextDouble() * 0.014;
      final y = ((ph + t * sp) % 1.0);
      final x = -0.25 + x0 * 1.5 + 0.03 * math.sin(t * 1.3 + i);
      final a = math.sin(y * math.pi); // плавно появляется и тает
      canvas.drawCircle(Offset(x * s, (-0.25 + y * 1.5) * s), r * s, Paint()..color = Colors.white.withValues(alpha: 0.75 * a));
    }

    // Гирлянда: провод с провисами и мигающие лампочки по кругу
    const n = 14;
    final wire = Path();
    for (var k = 0; k <= 140; k++) {
      final a = 2 * math.pi * k / 140 - math.pi / 2;
      final sag = 0.03 * s * math.pow(math.sin(math.pi * ((k * n / 140) % 1.0)), 2);
      final p = ctr + Offset(math.cos(a), math.sin(a)) * (R + 0.01 * s + sag);
      k == 0 ? wire.moveTo(p.dx, p.dy) : wire.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(wire, Paint()..style = PaintingStyle.stroke..strokeWidth = math.max(1, s * 0.008)..color = const Color(0xFF1B5E20));
    for (var i = 0; i < n; i++) {
      final a = 2 * math.pi * (i + 0.5) / n - math.pi / 2;
      final p = ctr + Offset(math.cos(a), math.sin(a)) * (R + 0.045 * s);
      final col = _bulbs[i % _bulbs.length];
      final on = 0.45 + 0.55 * (0.5 + 0.5 * math.sin(t * 3.2 + i * 1.7));
      canvas.drawCircle(p, 0.05 * s, Paint()..color = col.withValues(alpha: 0.35 * on)..maskFilter = MaskFilter.blur(BlurStyle.normal, 0.04 * s));
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(a + math.pi / 2);
      canvas.drawRect(Rect.fromCenter(center: Offset(0, -0.03 * s), width: 0.024 * s, height: 0.016 * s), Paint()..color = const Color(0xFF9E9E9E));
      canvas.drawOval(Rect.fromCenter(center: Offset(0, 0.004 * s), width: 0.042 * s, height: 0.06 * s), Paint()..color = Color.lerp(col.withValues(alpha: 0.5), col, on)!);
      canvas.restore();
    }

    // Сугроб на верхушке колец
    final snow = Path();
    const a0 = -math.pi * 0.86, a1 = -math.pi * 0.14;
    for (var k = 0; k <= 60; k++) {
      final a = a0 + (a1 - a0) * k / 60;
      final f = math.sin(math.pi * k / 60);
      final h = (0.012 + 0.045 * f + 0.01 * math.sin(k * 0.55)) * s;
      final p = ctr + Offset(math.cos(a), math.sin(a)) * (R + h);
      k == 0 ? snow.moveTo(p.dx, p.dy) : snow.lineTo(p.dx, p.dy);
    }
    for (var k = 60; k >= 0; k--) {
      final a = a0 + (a1 - a0) * k / 60;
      final p = ctr + Offset(math.cos(a), math.sin(a)) * (R - 0.02 * s);
      snow.lineTo(p.dx, p.dy);
    }
    snow.close();
    canvas.drawPath(snow.shift(Offset(0, 0.008 * s)), Paint()..color = const Color(0xFFB0BEC5));
    canvas.drawPath(snow, Paint()..color = const Color(0xFFF8FBFF));
    // Сосульки
    for (var i = 0; i < 7; i++) {
      final a = a0 + (a1 - a0) * (i + 0.5) / 7;
      final base = ctr + Offset(math.cos(a), math.sin(a)) * (R - 0.018 * s);
      final len = (0.03 + 0.025 * ((i * 37) % 3)) * s;
      final ice = Path()
        ..moveTo(base.dx - 0.012 * s, base.dy)
        ..lineTo(base.dx + 0.012 * s, base.dy)
        ..lineTo(base.dx, base.dy + len)
        ..close();
      canvas.drawPath(ice, Paint()..color = const Color(0xFFE1F5FE).withValues(alpha: 0.9));
    }
  }

  @override
  bool shouldRepaint(_XmasPainter old) => old.t != t;
}

// ---------- Новогоднее меню ----------

enum XmasKind { snow, garland, hat, icicles }

/// Украшение пункта меню: сугроб, гирлянда, шапка на иконке или сосульки.
/// Вне праздников возвращает пункт как есть.
class XmasTile extends StatelessWidget {
  const XmasTile({super.key, required this.kind, required this.child});
  final XmasKind kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!festiveNow) return child;
    Widget at({double? top, double? left, double? right, double? width, double? height, required Widget child}) =>
        Positioned(top: top, left: left, right: right, width: width, height: height, child: IgnorePointer(child: child));
    final deco = switch (kind) {
      XmasKind.snow => at(top: -2, left: 10, right: 10, height: 18, child: CustomPaint(painter: _DriftPainter(seed: 3))),
      XmasKind.icicles => at(top: 0, left: 10, right: 10, height: 16, child: CustomPaint(painter: _IciclePainter())),
      XmasKind.garland => at(top: -3, left: 6, right: 6, height: 18, child: const XmasGarland(swagWidth: 46)),
      XmasKind.hat => at(left: 13, top: 3, width: 26, height: 20, child: CustomPaint(painter: _MiniHatPainter())),
    };
    return Stack(clipBehavior: Clip.none, children: [child, deco]);
  }
}

/// Гирлянда с провисами и мигающими лампочками на всю ширину.
class XmasGarland extends StatefulWidget {
  const XmasGarland({super.key, this.swagWidth = 64});
  final double swagWidth;

  @override
  State<XmasGarland> createState() => _XmasGarlandState();
}

class _XmasGarlandState extends State<XmasGarland> with SingleTickerProviderStateMixin, _Clock {
  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: AnimatedBuilder(
          animation: seconds,
          builder: (_, __) => CustomPaint(size: Size.infinite, painter: _GarlandPainter(seconds.value, widget.swagWidth)),
        ),
      );
}

class _GarlandPainter extends CustomPainter {
  _GarlandPainter(this.t, this.swagW);
  final double t, swagW;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final n = math.max(2, (w / swagW).round());
    final sw = w / n, y0 = h * 0.12, sag = h * 0.45;
    Offset at(int i, double f) => Offset(sw * (i + f), y0 + 4 * sag * f * (1 - f));
    final wire = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFF2E7D32);
    final path = Path()..moveTo(0, y0);
    for (var i = 0; i < n; i++) {
      path.quadraticBezierTo(sw * (i + 0.5), y0 + 2 * sag, sw * (i + 1), y0);
    }
    canvas.drawPath(path, wire);
    var b = 0;
    for (var i = 0; i < n; i++) {
      for (final f in const [0.25, 0.5, 0.75]) {
        final p = at(i, f);
        final col = _XmasPainter._bulbs[b % _XmasPainter._bulbs.length];
        final on = 0.4 + 0.6 * (0.5 + 0.5 * math.sin(t * 3 + b * 1.9));
        canvas.drawCircle(p + const Offset(0, 5), 7, Paint()..color = col.withValues(alpha: 0.3 * on)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
        canvas.drawRect(Rect.fromCenter(center: p + const Offset(0, 1.5), width: 3.5, height: 3), Paint()..color = const Color(0xFF9E9E9E));
        canvas.drawOval(Rect.fromCenter(center: p + const Offset(0, 6), width: 6, height: 8.5), Paint()..color = Color.lerp(col.withValues(alpha: 0.45), col, on)!);
        b++;
      }
    }
  }

  @override
  bool shouldRepaint(_GarlandPainter old) => old.t != t;
}

/// Сугробик вдоль верхнего края.
class _DriftPainter extends CustomPainter {
  _DriftPainter({this.seed = 1});
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final p = Path()..moveTo(0, 0);
    for (var x = 0.0; x <= w; x += 4) {
      final y = h * (0.45 + 0.3 * math.sin(x / 23 + seed) + 0.15 * math.sin(x / 9 + seed * 2));
      p.lineTo(x, y.clamp(2.0, h));
    }
    p
      ..lineTo(w, 0)
      ..close();
    canvas.drawPath(p.shift(const Offset(0, 1.2)), Paint()..color = const Color(0xFFB0BEC5).withValues(alpha: 0.7));
    canvas.drawPath(p, Paint()..color = const Color(0xFFF8FBFF));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Полоска снега с сосульками разной длины.
class _IciclePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, 4), const Radius.circular(2)), Paint()..color = const Color(0xFFF8FBFF));
    final ice = Paint()..color = const Color(0xFFE1F5FE).withValues(alpha: 0.9);
    var i = 0;
    for (var x = 8.0; x < w - 4; x += 13, i++) {
      final len = h * (0.45 + 0.55 * ((i * 7) % 5) / 4);
      canvas.drawPath(
        Path()
          ..moveTo(x - 2.5, 3)
          ..lineTo(x + 2.5, 3)
          ..lineTo(x, len)
          ..close(),
        ice,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Маленькая шапка Деда Мороза — надевается на иконку.
class _MiniHatPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.save();
    canvas.translate(w * 0.42, h * 0.78);
    canvas.rotate(-0.25);
    final cap = Path()
      ..moveTo(-w * 0.4, 0)
      ..cubicTo(-w * 0.32, -h * 0.85, w * 0.25, -h * 0.95, w * 0.5, -h * 0.3)
      ..cubicTo(w * 0.32, -h * 0.5, w * 0.3, -h * 0.25, w * 0.4, 0)
      ..close();
    canvas.drawPath(cap, Paint()..color = const Color(0xFFD62828));
    canvas.drawCircle(Offset(w * 0.5, -h * 0.28), h * 0.17, Paint()..color = Colors.white);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: w * 0.92, height: h * 0.26), Radius.circular(h * 0.13)),
      Paint()..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Тихий снегопад поверх области (касания проходят насквозь).
class XmasSnowfall extends StatefulWidget {
  const XmasSnowfall({super.key, this.count = 34});
  final int count;

  @override
  State<XmasSnowfall> createState() => _XmasSnowfallState();
}

class _XmasSnowfallState extends State<XmasSnowfall> with SingleTickerProviderStateMixin, _Clock {
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: seconds,
            builder: (_, __) => CustomPaint(size: Size.infinite, painter: _SnowfallPainter(seconds.value, widget.count)),
          ),
        ),
      );
}

class _SnowfallPainter extends CustomPainter {
  _SnowfallPainter(this.t, this.count);
  final double t;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(11);
    for (var i = 0; i < count; i++) {
      final x0 = rnd.nextDouble(), sp = 0.025 + rnd.nextDouble() * 0.035, ph = rnd.nextDouble(), r = 1.0 + rnd.nextDouble() * 2.0;
      final y = (ph + t * sp) % 1.0;
      final x = (x0 + 0.02 * math.sin(t * 0.9 + i)) * size.width;
      canvas.drawCircle(Offset(x, y * size.height), r, Paint()..color = Colors.white.withValues(alpha: 0.35 + 0.25 * math.sin(i.toDouble()).abs()));
    }
  }

  @override
  bool shouldRepaint(_SnowfallPainter old) => old.t != t;
}

/// Статичный «стеклянный» фон тёмной темы: почти чёрный с мягкими оранжевыми пятнами света.
/// Не анимируется — батарею не тратит. Полупрозрачные карточки поверх него выглядят как стекло.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(painter: _GlassBackdropPainter(), size: Size.infinite)),
      );
}

class _GlassBackdropPainter extends CustomPainter {
  const _GlassBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..color = const Color(0xFF060607));
    void glow(Offset c, double radius, Color color) {
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: c, radius: radius)),
      );
    }

    final w = size.width, h = size.height, m = math.max(w, h);
    glow(Offset(w * 0.95, h * 0.08), m * 0.55, kAccent.withValues(alpha: 0.26));
    glow(Offset(w * 0.05, h * 0.62), m * 0.5, const Color(0xFFFF5A1F).withValues(alpha: 0.16));
    glow(Offset(w * 0.6, h * 1.02), m * 0.45, kOrange.withValues(alpha: 0.18));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
