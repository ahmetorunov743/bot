import 'glass.dart';
import 'package:flutter/material.dart';

import 'i18n.dart';
import 'theme.dart';

/// Кнопка «подробнее» (как в Google Play Console): простым языком, что это и зачем это бизнесу.
/// В текстах — только что делает функция и названия моделей. Никаких расходов, бюджетов и лимитов.
class InfoButton extends StatelessWidget {
  const InfoButton(this.title, this.body, {super.key, this.size = 20});
  final String title;
  final String body;
  final double size;

  static void show(BuildContext context, String title, String body) {
    showGlassSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.info_outline, color: kAccent),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              ]),
              const SizedBox(height: 14),
              Text(body, style: const TextStyle(fontSize: 15, height: 1.45)),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Понятно'))),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tr('Подробнее'),
        visualDensity: VisualDensity.compact,
        iconSize: size,
        icon: Icon(Icons.help_outline, color: KColors.of(context).muted),
        onPressed: () => show(context, title, body),
      );
}
