import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'i18n.dart';
import 'main.dart';
import 'theme.dart';
import 'visuals.dart';

/// Проверка обновлений. Сервер (app_config → app_version) хранит два числа:
///  - min_build: сборка ниже — дальше не пускаем, только «Обновить» (глобальное обновление);
///  - latest_build: сборка ниже — пускаем, но показываем плашку «Есть новая версия».
/// Нет связи с сервером — пускаем (не запираем людей из-за плохого интернета).
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.child});
  final Widget child;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  int _min = 0, _latest = 0;
  bool _hideSoft = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Вернулся в приложение — проверяем снова (вдруг вышло обновление, пока оно было свёрнуто)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    try {
      final v = await supa.rpc('app_version').timeout(const Duration(seconds: 10));
      if (v is! Map || !mounted) return;
      setState(() {
        _min = (v['min_build'] as num?)?.toInt() ?? 0;
        _latest = (v['latest_build'] as num?)?.toInt() ?? 0;
      });
    } catch (_) {/* нет связи — не мешаем */}
  }

  Future<void> _update() async {
    if (kIsWeb) {
      // Сайт: просто перезагружаем страницу — подтянется свежая версия
      await launchUrl(Uri.base, webOnlyWindowName: '_self');
      return;
    }
    final market = Uri.parse('market://details?id=$kPackageName');
    final ok = await launchUrl(market, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok) await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$kPackageName'), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    if (appBuild < _min) return _blocked(context);
    final soft = appBuild < _latest && !_hideSoft;
    return Stack(children: [
      widget.child,
      if (soft)
        Positioned(
          left: 12,
          right: 12,
          top: 62, // под заголовком, чтобы не закрывать поле ввода
          child: SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Material(
                  elevation: 6,
                  color: KColors.of(context).card,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                    child: Row(children: [
                      Icon(Icons.system_update_rounded, color: kAccent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(tr('Вышла новая версия Kimaro'))),
                      TextButton(onPressed: _update, child: Text(tr('Обновить'))),
                      IconButton(
                        tooltip: tr('Позже'),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => setState(() => _hideSoft = true),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _blocked(BuildContext context) {
    final k = KColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const KoreshOrb(size: 96),
                const SizedBox(height: 28),
                Text(tr('Нужно обновить Kimaro'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                Text(
                  kIsWeb
                      ? tr('Мы выпустили большое обновление. Обнови страницу, чтобы продолжить.')
                      : tr('Мы выпустили большое обновление. Эта версия больше не работает — обнови приложение в Google Play, чтобы продолжить.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: k.muted, height: 1.4),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _update,
                    icon: const Icon(Icons.system_update_rounded),
                    label: Text(kIsWeb ? tr('Обновить страницу') : tr('Обновить в Google Play')),
                  ),
                ),
                TextButton(onPressed: _check, child: Text(tr('Я уже обновил'))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
