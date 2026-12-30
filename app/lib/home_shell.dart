import 'package:flutter/material.dart';
import 'icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_screen.dart';
import 'code_screen.dart';
import 'glass.dart';
import 'i18n.dart';
import 'projects_screen.dart';
import 'theme.dart';

/// Главный каркас: 4 вкладки (Чат · Проекты · Код · Новое) и плавающая стеклянная панель снизу.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  final _built = <int>{0}; // вкладку строим при первом открытии — не грузим Код и Проекты зря
  bool _unread = false;

  @override
  void initState() {
    super.initState();
    whatsNewUnread().then((v) {
      if (mounted) setState(() => _unread = v);
    });
  }

  void _go(int i) {
    if (i == 3 && _unread) {
      markWhatsNewRead();
      _unread = false;
    }
    setState(() {
      _tab = i;
      _built.add(i);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Клавиатура открыта — панель прячем, чтобы не мешала полю ввода
    final keyboard = MediaQuery.of(context).viewInsets.bottom > 0;
    final pages = <Widget>[
      const ChatScreen(),
      _built.contains(1) ? const ProjectsScreen() : const SizedBox(),
      _built.contains(2) ? const CodeScreen() : const SizedBox(),
      _built.contains(3) ? const WhatsNewScreen() : const SizedBox(),
    ];
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0); // «назад» с любой вкладки — в чат
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: IndexedStack(index: _tab, children: pages),
        bottomNavigationBar: keyboard ? null : KimaroNavBar(index: _tab, onTap: _go, newsBadge: _unread),
      ),
    );
  }
}

/// Нижняя панель: стекло, радиус 56, линейные иконки одной толщины.
/// Активная вкладка — светлый янтарь + мягкая подложка тёмного янтаря (20%), анимация 220 мс.
class KimaroNavBar extends StatelessWidget {
  const KimaroNavBar({super.key, required this.index, required this.onTap, this.newsBadge = false});
  final int index;
  final ValueChanged<int> onTap;
  final bool newsBadge;

  @override
  Widget build(BuildContext context) {
    final items = [
      (PhosphorIconsRegular.chatCircle, tr('Чат')),
      (PhosphorIconsRegular.books, tr('Проекты')),
      (PhosphorIconsRegular.code, tr('Код')),
      (PhosphorIconsRegular.sparkle, tr('Новое')),
    ];
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: GlassSurface(
              radius: 56,
              padding: const EdgeInsets.all(6),
              child: Row(children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _NavItem(
                      icon: items[i].$1,
                      label: items[i].$2,
                      active: i == index,
                      badge: i == 3 && newsBadge,
                      onTap: () => onTap(i),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.label, required this.active, required this.badge, required this.onTap});
  final IconData icon;
  final String label;
  final bool active, badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final muted = KColors.of(context).muted;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = active ? (dark ? kAccent : kAccentDeep) : muted; // на белом светлый янтарь не читается
    return Semantics(
      selected: active,
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: 54,
          decoration: ShapeDecoration(
            color: active ? kAccentDeep.withValues(alpha: 0.20) : Colors.transparent,
            shape: const StadiumBorder(),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Stack(clipBehavior: Clip.none, children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: Icon(icon, key: ValueKey(active), size: 24, color: color),
              ),
              if (badge)
                Positioned(
                  right: -3,
                  top: -1,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: kAccent, shape: BoxShape.circle, border: Border.all(color: kBgDark, width: 1.5)),
                  ),
                ),
            ]),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 220),
              style: TextStyle(fontSize: 11.5, fontWeight: active ? FontWeight.w600 : FontWeight.w500, color: color),
              child: Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------- «Новое»: что появилось в обновлениях ----------

class WhatsNewEntry {
  const WhatsNewEntry(this.build, this.version, this.title, this.points, {this.shots = const []});
  final int build;
  final String version, title;
  final List<String> points;
  final List<String> shots; // скрины обновлённых мест: assets/whats_new/<имя>.jpg
}

/// Свежее — сверху. Поднял build в pubspec — добавь сюда запись, и у всех загорится точка на вкладке «Новое».
const kWhatsNew = <WhatsNewEntry>[
  WhatsNewEntry(29, '0.8.0', 'Новый дизайн', shots: ['chat', 'projects', 'account', 'appearance', 'new'], [
    'Мягкая янтарная палитра и графитовый фон вместо резких цветов',
    'Стеклянные меню, шторки и диалоги, плавные углы как в iPhone',
    'Нижняя панель: Чат, Проекты, Код и Новое',
    'Раздел «Вид» в настройках: тема, палитры, шрифт и размер текста',
    'В звонке — выбор голоса и живой текст разговора',
    'Починили «Забыл пароль» и озвучку длинных сообщений',
  ]),
  WhatsNewEntry(28, '0.7.9', 'Стекло везде', [
    'Полупрозрачные кнопки и карточки во всём приложении',
  ]),
  WhatsNewEntry(27, '0.7.8', 'Новый экран подписки', shots: ['subscription'], [
    'Тарифы рядом на компьютере, «Подробнее» про Бизнес',
  ]),
  WhatsNewEntry(26, '0.7.7', 'Плагины для всех', shots: ['plugins'], [
    'GitHub, почта, Google Диск, Spotify и Figma — на любом тарифе',
    'Диагностика машин — в Pro и Бизнесе',
  ]),
  WhatsNewEntry(25, '0.7.6', 'Быстрее и надёжнее', [
    'Вход через Google прямо в приложении',
    'Звонок отвечает быстрее, чат думает быстрее',
  ]),
  WhatsNewEntry(23, '0.7.4', 'Проекты и Команда', [
    'До 70 ассистентов разом работают над одной большой задачей',
  ]),
];

const _seenKey = 'whats_new_seen';

Future<bool> whatsNewUnread() async {
  try {
    final seen = (await SharedPreferences.getInstance()).getInt(_seenKey);
    if (seen == null) {
      // Первый запуск: прошлые обновления не подсвечиваем
      await markWhatsNewRead();
      return false;
    }
    return seen < kWhatsNew.first.build;
  } catch (_) {
    return false;
  }
}

Future<void> markWhatsNewRead() async {
  try {
    await (await SharedPreferences.getInstance()).setInt(_seenKey, kWhatsNew.first.build);
  } catch (_) {}
}

class WhatsNewScreen extends StatelessWidget {
  const WhatsNewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Новое'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          for (var i = 0; i < kWhatsNew.length; i++) ...[
            _WhatsNewCard(entry: kWhatsNew[i], latest: i == 0, muted: k.muted, card: k.card),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _WhatsNewCard extends StatelessWidget {
  const _WhatsNewCard({required this.entry, required this.latest, required this.muted, required this.card});
  final WhatsNewEntry entry;
  final bool latest;
  final Color muted, card;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: ShapeDecoration(
        color: card,
        shape: smooth(24, side: BorderSide(color: latest ? kAccent.withValues(alpha: 0.45) : kGlassBorder)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (latest) ...[
            Icon(PhosphorIconsRegular.sparkle, size: 18, color: kAccent),
            const SizedBox(width: 8),
          ],
          Expanded(child: Text(tr(entry.title), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
          Text(entry.version, style: TextStyle(color: muted, fontSize: 12.5)),
        ]),
        const SizedBox(height: 10),
        for (final p in entry.points)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 7, right: 10),
                child: Container(width: 5, height: 5, decoration: BoxDecoration(color: latest ? kAccent : muted, shape: BoxShape.circle)),
              ),
              Expanded(child: Text(tr(p), style: const TextStyle(fontSize: 15, height: 1.4))),
            ]),
          ),
        // Скрины того места, где обновление: листаются вбок, по нажатию — на весь экран
        if (entry.shots.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 230,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entry.shots.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final path = 'assets/whats_new/${entry.shots[i]}.jpg';
                return GestureDetector(
                  onTap: () => _openShot(context, entry.shots, i),
                  child: Container(
                    decoration: ShapeDecoration(shape: smooth(18, side: const BorderSide(color: kGlassBorder))),
                    child: ClipRSuperellipse(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(path, height: 230, fit: BoxFit.cover, cacheHeight: 460),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ]),
    );
  }
}

/// Открыть «Новое» отдельным экраном (например, из настроек)
void openWhatsNew(BuildContext context) {
  markWhatsNewRead();
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WhatsNewScreen()));
}

/// Скрин на весь экран, листается вбок
void _openShot(BuildContext context, List<String> shots, int start) {
  Navigator.of(context).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black.withValues(alpha: 0.9),
    pageBuilder: (ctx, _, __) => GestureDetector(
      onTap: () => Navigator.of(ctx).pop(),
      child: SafeArea(
        child: PageView(
          controller: PageController(initialPage: start),
          children: [
            for (final s in shots)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(26),
                    child: InteractiveViewer(child: Image.asset('assets/whats_new/$s.jpg')),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  ));
}
