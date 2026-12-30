import 'glass.dart';
import 'package:flutter/material.dart';

import 'main.dart';
import 'theme.dart';
import 'i18n.dart';

Map<String, String> get _messageCats => {
  'rude': tr('Грубит / оскорбляет'),
  'wrong': tr('Ошибается / врёт'),
  'dangerous': tr('Опасный совет'),
  'misunderstood': tr('Не понял меня'),
  'other': tr('Другое'),
};
Map<String, String> get _supportCats => {
  'bug': tr('Баг в приложении'),
  'voice': tr('Голос / звонок'),
  'payment': tr('Оплата / подписка'),
  'idea': tr('Идея'),
  'support': tr('Другой вопрос'),
};

/// Жалоба на ответ кореша (messageId) или обращение в техподдержку (без него).
/// Всё уходит в админку; пишем в таблицу reports, права режет RLS на сервере.
Future<void> showSupportSheet(BuildContext context, {int? messageId, String? category}) async {
  final cats = messageId != null ? _messageCats : _supportCats;
  String cat = category != null && cats.containsKey(category) ? category : cats.keys.first;
  final comment = TextEditingController();
  bool sending = false;
  final messenger = ScaffoldMessenger.of(context);
  await showGlassSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(messageId != null ? tr('Что не так с ответом?') : tr('Техподдержка'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(messageId != null ? tr('Жалобу увидит команда и поправит кореша.') : tr('Опиши проблему — ответим и починим.'),
              style: TextStyle(color: KColors.of(ctx).muted)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in cats.entries)
              ChoiceChip(label: Text(e.value), selected: cat == e.key, onSelected: (_) => set(() => cat = e.key)),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: comment,
            maxLength: 2000,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(hintText: messageId != null ? tr('Подробнее (необязательно)') : tr('Что случилось?')),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: sending
                  ? null
                  : () async {
                      final text = comment.text.trim();
                      if (messageId == null && text.isEmpty) {
                        messenger.showSnackBar(SnackBar(content: Text(tr('Напиши пару слов, что случилось'))));
                        return;
                      }
                      set(() => sending = true);
                      try {
                        await supa.from('reports').insert({
                          'user_id': supa.auth.currentUser!.id,
                          'message_id': messageId,
                          'reason': messageId != null ? 'user_report' : 'support',
                          'category': cat,
                          if (text.isNotEmpty) 'comment': text,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        messenger.showSnackBar(SnackBar(
                            content: Text(messageId != null ? tr('Жалоба отправлена, разберёмся 🤝') : tr('Отправил в поддержку, ответим 🤝'))));
                      } catch (_) {
                        set(() => sending = false);
                        messenger.showSnackBar(SnackBar(content: Text(tr('Не отправилось. Попробуй позже'))));
                      }
                    },
              child: Text(sending ? tr('Отправляю…') : tr('Отправить')),
            ),
          ),
        ]),
      ),
    ),
  );
  comment.dispose();
}
