import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'theme.dart';

/// Стекло для всплывающих элементов: фон rgba(23,23,28,0.62) + размытие 28,
/// обводка 1 px белым 10%, мягкая тень (чёрная 35%, blur 30, вниз на 8). Углы — суперэллипс, как в iOS.
/// На светлой теме — светлое стекло.
class GlassSurface extends StatelessWidget {
  const GlassSurface({super.key, required this.child, this.radius = 28, this.borderRadius, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final BorderRadius? borderRadius; // для шторки: скруглены только верхние углы
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final br = borderRadius ?? BorderRadius.circular(radius);
    final shape = RoundedSuperellipseBorder(
      borderRadius: br,
      side: BorderSide(color: dark ? kGlassBorder : Colors.black.withValues(alpha: 0.06)),
    );
    return DecoratedBox(
      // Тень снаружи стекла
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(borderRadius: br),
        shadows: const [BoxShadow(color: Color(0x59000000), blurRadius: 30, offset: Offset(0, 8))],
      ),
      child: ClipRSuperellipse(
        borderRadius: br,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: DecoratedBox(
            decoration: ShapeDecoration(shape: shape, color: dark ? kGlassFill : const Color(0xD9FFFFFF)),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Ручка-полоска сверху шторки
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.only(top: 10, bottom: 6),
          width: 38,
          height: 5,
          decoration: ShapeDecoration(color: KColors.of(context).muted.withValues(alpha: 0.5), shape: const StadiumBorder()),
        ),
      );
}

/// Шторка снизу из стекла (радиус 40, ручка сверху). Те же параметры, что у showModalBottomSheet.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool showDragHandle = true,
  bool useSafeArea = false,
  bool isDismissible = true,
  bool enableDrag = true,
  BoxConstraints? constraints,
  Color? backgroundColor, // не используется: фон — стекло
  ShapeBorder? shape, // не используется: форма — суперэллипс 40
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    constraints: constraints,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (ctx) => GlassSurface(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (showDragHandle) const SheetHandle(),
            Flexible(child: builder(ctx)),
          ]),
        ),
      ),
    ),
  );
}

/// Диалог из стекла (радиус 28). Замена AlertDialog: те же title / content / actions.
class GlassDialog extends StatelessWidget {
  const GlassDialog({super.key, this.title, this.content, this.actions});
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: GlassSurface(
          radius: 28,
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
          child: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null)
                DefaultTextStyle(style: t.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700), child: title!),
              if (title != null && content != null) const SizedBox(height: 12),
              if (content != null)
                Flexible(
                  child: SingleChildScrollView(
                    child: DefaultTextStyle(style: t.textTheme.bodyLarge!.copyWith(height: 1.4), child: content!),
                  ),
                ),
              if (actions != null && actions!.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(alignment: WrapAlignment.end, spacing: 4, runSpacing: 4, children: actions!),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Пункт стеклянного меню
class GlassMenuItem<T> {
  const GlassMenuItem(this.value, this.label, {this.icon, this.danger = false});
  final T value;
  final String label;
  final IconData? icon;
  final bool danger; // красный — только «Удалить» и «Выйти»
}

/// Кнопка «три точки» со стеклянным меню (радиус 28, пункты разделены тонкими линиями 7%).
class GlassMenuButton<T> extends StatelessWidget {
  const GlassMenuButton({super.key, required this.items, required this.onSelected, this.icon, this.tooltip});
  final List<GlassMenuItem<T>> Function() items;
  final ValueChanged<T> onSelected;
  final Widget? icon;
  final String? tooltip;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final anchor = topLeft & box.size;
    final list = items();
    final v = await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'menu',
      barrierColor: Colors.black.withValues(alpha: 0.12),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, a, b) => _GlassMenu<T>(anchor: anchor, items: list, screen: overlay.size),
      transitionBuilder: (ctx, a, b, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
      ),
    );
    if (v != null) onSelected(v);
  }

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        icon: icon ?? const Icon(Icons.more_horiz),
        onPressed: () => _open(context),
      );
}

class _GlassMenu<T> extends StatelessWidget {
  const _GlassMenu({required this.anchor, required this.items, required this.screen});
  final Rect anchor;
  final List<GlassMenuItem<T>> items;
  final Size screen;

  @override
  Widget build(BuildContext context) {
    const width = 236.0;
    final k = KColors.of(context);
    final left = (anchor.right - width).clamp(12.0, screen.width - width - 12);
    final below = anchor.bottom + items.length * 54 + 24 < screen.height;
    return Stack(children: [
      Positioned(
        left: left,
        top: below ? anchor.bottom + 6 : null,
        bottom: below ? null : screen.height - anchor.top + 6,
        width: width,
        child: GlassSurface(
          radius: 28,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 0.6, indent: 18, endIndent: 18, color: kHairline),
                InkWell(
                  onTap: () => Navigator.of(context).pop(items[i].value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    child: Row(children: [
                      Expanded(
                        child: Text(items[i].label,
                            style: TextStyle(fontSize: 16.5, color: items[i].danger ? kDanger : Theme.of(context).colorScheme.onSurface)),
                      ),
                      if (items[i].icon != null) Icon(items[i].icon, size: 20, color: items[i].danger ? kDanger : k.muted),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    ]);
  }
}
