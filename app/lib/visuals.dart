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
                  gradient: RadialGradient(
                    center: const Alignment(-0.3, -0.4),
                    colors: [Color.lerp(kAccent, Colors.white, 0.45)!, kAccent, Color.lerp(kAccent, Colors.black, 0.35)!],
                    stops: const [0, 0.45, 1],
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
            gradient: SweepGradient(colors: [Colors.transparent, Colors.transparent, kAccent, kOrange], stops: [0, 0.4, 0.75, 1]),
          ),
          child: Padding(
            padding: EdgeInsets.all(w),
            child: Container(decoration: BoxDecoration(shape: BoxShape.circle, color: widget.bg ?? Theme.of(context).scaffoldBackgroundColor)),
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
