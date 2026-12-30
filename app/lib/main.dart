import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'business_data.dart';
import 'admin_screen.dart';
import 'auth_screen.dart';
import 'new_password_screen.dart';
import 'billing.dart';
import 'home_shell.dart';
import 'config.dart';
import 'onboarding_screen.dart';
import 'theme.dart';
import 'update_gate.dart';
import 'visuals.dart';
import 'i18n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadThemeMode();
  await loadPalette();
  await loadAppearance();
  await loadLang();
  // Сессия сохраняется на устройстве (на вебе — в localStorage) и сама обновляется
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
  runApp(const KoreshApp());
  CompanyHost.resume(); // сайт: папка компании снова на связи

}

final supa = Supabase.instance.client;

/// Корневой навигатор: нужен, чтобы открыть экран нового пароля из обработчика входа
final appNavigator = GlobalKey<NavigatorState>();

class KoreshApp extends StatelessWidget {
  const KoreshApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (_, lang, __) => ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, __) => ValueListenableBuilder<KPalette>(
      valueListenable: palette,
      builder: (_, pal, __) => ValueListenableBuilder<String>(
      valueListenable: fontChoice,
      builder: (_, font, __) => ValueListenableBuilder<double>(
      valueListenable: textScale,
      builder: (_, scale, __) => MaterialApp(
        key: ValueKey(lang),
        title: 'Kimaro',
        locale: Locale(lang),
        supportedLocales: [for (final c in kLangs.keys) Locale(c)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        navigatorKey: appNavigator,
        home: const StartGate(),
        // Проверка обновлений над всеми экранами (update_gate.dart)
        // Размер текста из раздела «Вид» (поверх системного)
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final sys = mq.textScaler.scale(1.0);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear((sys * scale).clamp(0.8, 1.6))),
            child: UpdateGate(child: child ?? const SizedBox()),
          );
        },
      ),
      ),
      ),
      ),
      ),
    );
  }
}

/// Нет аккаунта → вход. Есть аккаунт без имени → знакомство. Иначе → чат.
class StartGate extends StatefulWidget {
  const StartGate({super.key});

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  late final StreamSubscription<AuthState> _sub;
  String? _uid;
  Future<bool>? _profile;

  @override
  void initState() {
    super.initState();
    _apply(supa.auth.currentSession);
    _sub = supa.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.tokenRefreshed) return;
      _apply(s.session);
      // Пришёл по ссылке «Сбросить пароль» из письма — сразу просим придумать новый
      if (s.event == AuthChangeEvent.passwordRecovery) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = appNavigator.currentContext;
          if (ctx != null) Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => const NewPasswordScreen()));
        });
      }
    });
  }

  void _apply(Session? s) {
    final user = s?.user;
    // Анонимные сессии из старых версий больше не пускаем — нужен аккаунт
    final uid = (user == null || user.isAnonymous) ? null : user.id;
    if (uid == _uid && _profile != null) return;
    resetAdminCache(); // сменился аккаунт — права админа спросим заново
    // Google Play: подтянуть покупки и продления подписки (только Android)
    if (uid != null && Billing.supported) {
      unawaited(Billing.instance.init().then((_) => Billing.instance.sync()));
    }
    setState(() {
      _uid = uid;
      _profile = uid == null ? null : _hasProfile(uid);
    });
  }

  Future<bool> _hasProfile(String uid) async {
    // Уже знакомились на этом устройстве — сразу в чат, без ожидания сервера
    final prefs = await SharedPreferences.getInstance();
    final key = 'has_profile_$uid';
    if (prefs.getBool(key) == true) return true;
    final p = await supa.from('profiles').select('name').eq('id', uid).maybeSingle().timeout(const Duration(seconds: 20));
    final ok = p != null && (p['name'] as String?)?.isNotEmpty == true;
    if (ok) await prefs.setBool(key, true);
    return ok;
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  String _explain(Object e) {
    final es = e.toString();
    if (e is TimeoutException || es.contains('SocketException') || es.contains('ClientException') || es.contains('Failed to fetch')) {
      return tr('Нет связи с сервером 😕\nПроверь интернет или VPN и жми «Ещё раз».');
    }
    return tr('Что-то пошло не так. Попробуй ещё раз.');
  }

  @override
  Widget build(BuildContext context) {
    if (_uid == null) return const AuthScreen();
    return FutureBuilder<bool>(
      key: ValueKey(_uid),
      future: _profile,
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_explain(snap.error!), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => setState(() => _profile = _hasProfile(_uid!)),
                    child: Text(tr('Ещё раз')),
                  ),
                  TextButton(onPressed: () => supa.auth.signOut(), child: Text(tr('Выйти'))),
                ]),
              ),
            ),
          );
        }
        if (!snap.hasData) return const Scaffold(body: Center(child: KoreshOrb(size: 72)));
        return snap.data!
            ? HomeShell(key: ValueKey('home-$_uid'))
            : OnboardingScreen(onDone: () {
            SharedPreferences.getInstance().then((p) => p.setBool('has_profile_$_uid', true));
            setState(() => _profile = Future.value(true));
          });
      },
    );
  }
}
