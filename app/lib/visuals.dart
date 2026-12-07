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
  bool shouldRepaint(_AuroraPainter old) => old.t != t || old.dark != dark;
}

/// Логотип Кореша: янтарное ядро и кольца, крутятся (как на загрузке сайта).
class KoreshOrb extends StatefulWidget {
  const KoreshOrb({super.key, this.size = 96});
  final double size;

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
          return Stack(alignment: Alignment.center, children: [
            Transform.rotate(angle: v * 2 * math.pi, child: _ring(s, 3)),
            Transform.rotate(angle: -v * 2 * math.pi * 0.65, child: _ring(s * 0.78, 2, opacity: 0.6)),
            Transform.scale(
              scale: breathe,
              child: Container(
                width: s * 0.46,
                height: s * 0.46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    center: Alignment(-0.3, -0.4),
                    colors: [Color(0xFFFFD36B), kAccent, Color(0xFFB36B00)],
                    stops: [0, 0.45, 1],
                  ),
                  boxShadow: [BoxShadow(color: kAccent.withValues(alpha: 0.55), blurRadius: s * 0.35)],
                ),
              ),
            ),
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
            gradient: SweepGradient(colors: [Colors.transparent, Colors.transparent, kAccent, kOrange], stops: const [0, 0.4, 0.75, 1]),
          ),
          child: Padding(
            padding: EdgeInsets.all(w),
            child: Container(decoration: BoxDecoration(shape: BoxShape.circle, color: Theme.of(context).scaffoldBackgroundColor)),
          ),
        ),
      );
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
