import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'legal.dart';
import 'main.dart';
import 'theme.dart';
import 'visuals.dart';
import 'i18n.dart';

/// Вход / регистрация по почте и паролю. Сессия хранится на устройстве — второй раз вводить не надо.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _signup = false;
  bool _busy = false;
  bool _hide = true;
  bool _agree = false;
  String? _error;
  String? _info;

  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  // Сюда ведут письма (подтверждение почты, сброс пароля) — и с сайта, и из APK, а не на localhost
  static const _redirect = 'https://kimaro.io/';
  // Куда соцсеть вернёт в приложение на телефоне (этот адрес ловит AndroidManifest)
  static const _appRedirect = 'com.orvena.kimaro://login-callback/';

  /// Какие входы через соцсети включены на сервере (google, github)
  Set<String> _providers = {};

  @override
  void initState() {
    super.initState();
    _loadProviders();
  }

  Future<void> _loadProviders() async {
    try {
      final r = await http
          .get(Uri.parse('$supabaseUrl/auth/v1/settings'), headers: {'apikey': supabaseAnonKey})
          .timeout(const Duration(seconds: 10));
      final ext = (jsonDecode(r.body) as Map)['external'] as Map;
      if (mounted) setState(() => _providers = {for (final e in ext.entries) if (e.value == true) e.key as String});
    } catch (_) {}
  }

  Future<void> _oauth(OAuthProvider p, String id, String title) async {
    if (!_providers.contains(id)) {
      setState(() {
        _error = tr('Вход через {0} скоро включим. Пока заходи по почте.', [title]);
        _info = null;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      if (supa.auth.currentUser?.isAnonymous == true) await supa.auth.signOut();
      // Google в приложении — прямо на телефоне: выбор аккаунта Google, без браузера и сайта
      if (p == OAuthProvider.google && !kIsWeb) {
        final done = await _googleNative();
        if (done != false) return; // true — вошли, null — человек сам закрыл окно
        // false — на телефоне не вышло (нет Google-сервисов и т.п.): запасной путь через окно входа
      }
      await supa.auth.signInWithOAuth(
        p,
        redirectTo: kIsWeb ? _redirect : _appRedirect,
        authScreenLaunchMode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.inAppBrowserView, // окно поверх приложения — после входа само закрывается
      );
      // дальше вернёмся по ссылке, Supabase сам поднимет сессию, StartGate всё увидит
    } on AuthException catch (e) {
      setState(() => _error = _explain(e));
    } catch (_) {
      setState(() => _error = tr('Не открылся вход через {0}. Попробуй ещё раз.', [title]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Google Sign-In можно инициализировать только один раз за запуск — одноразовую строку держим вместе с ним
  static String? _gsiNonce;

  /// true — вошли, null — человек отменил, false — нативный вход недоступен (пойдём через окно входа)
  Future<bool?> _googleNative() async {
    try {
      final gsi = GoogleSignIn.instance;
      if (_gsiNonce == null) {
        // Случайная строка: Google вшивает её хэш в токен, Supabase сверяет — чужой токен не подсунуть
        final raw = base64Url.encode(List<int>.generate(32, (_) => Random.secure().nextInt(256)));
        await gsi.initialize(serverClientId: kGoogleWebClientId, nonce: sha256.convert(utf8.encode(raw)).toString());
        _gsiNonce = raw;
      }
      final acc = await gsi.authenticate(scopeHint: const ['email', 'profile']);
      final idToken = acc.authentication.idToken;
      if (idToken == null) return false;
      await supa.auth.signInWithIdToken(provider: OAuthProvider.google, idToken: idToken, nonce: _gsiNonce);
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      debugPrint('google native: ${e.code} ${e.description}');
      return false;
    } on AuthException {
      rethrow;
    } catch (e) {
      debugPrint('google native: $e');
      return false;
    }
  }

  Widget _social(String id, String title, Widget icon, Color bg, Color fg, OAuthProvider p) {
    final on = _providers.contains(id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SizedBox(
        height: 50,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            side: BorderSide(color: fg.withValues(alpha: 0.15)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _busy ? null : () => _oauth(p, id, title),
          child: Opacity(
            opacity: on ? 1 : 0.55,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              SizedBox(width: 22, child: Center(child: icon)),
              const SizedBox(width: 10),
              Text(tr('Войти через {0}', [title]), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            ]),
          ),
        ),
      ),
    );
  }

  String? _validate() {
    final e = _email.text.trim();
    if (!_emailRe.hasMatch(e) || e.length > 254) return tr('Проверь почту, брат — что-то не то.');
    if (_pass.text.length < 8) return tr('Пароль минимум 8 символов.');
    if (_pass.text.length > 72) return tr('Пароль слишком длинный (макс. 72).');
    if (_signup && !RegExp(r'(?=.*[A-Za-zА-Яа-я])(?=.*\d)').hasMatch(_pass.text)) {
      return tr('В пароле нужны и буквы, и цифры.');
    }
    if (_signup && !_agree) return tr('Нужно принять условия и политику.');
    return null;
  }

  Future<void> _submit() async {
    final err = _validate();
    setState(() {
      _error = err;
      _info = null;
    });
    if (err != null) return;
    setState(() => _busy = true);
    try {
      // Старая анонимная сессия (из прошлых версий) — выходим из неё
      if (supa.auth.currentUser?.isAnonymous == true) await supa.auth.signOut();
      if (_signup) {
        final res = await supa.auth.signUp(
          email: _email.text.trim(),
          password: _pass.text,
          emailRedirectTo: _redirect,
        );
        if (res.session == null) {
          setState(() => _info = tr('Отправил письмо на {0}. Подтверди почту и заходи.', [_email.text.trim()]));
        }
      } else {
        await supa.auth.signInWithPassword(email: _email.text.trim(), password: _pass.text);
      }
      // дальше StartGate сам увидит сессию
    } on AuthException catch (e) {
      setState(() => _error = _explain(e));
    } catch (_) {
      setState(() => _error = tr('Нет связи с сервером. Проверь интернет.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _explain(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login')) return tr('Неверная почта или пароль.'); // не говорим, что именно — чтобы не палить аккаунты
    if (m.contains('not confirmed')) return tr('Почта не подтверждена. Глянь письмо (и папку «Спам»).');
    if (m.contains('already registered') || m.contains('already been registered')) return tr('Такая почта уже есть. Жми «Войти».');
    if (m.contains('weak') || m.contains('pwned') || m.contains('leaked')) return tr('Пароль слишком простой или уже где-то утёк. Придумай другой.');
    if (e.statusCode == '429' || m.contains('rate limit')) return tr('Слишком много попыток. Подожди пару минут.');
    if (m.contains('signups not allowed')) return tr('Регистрация сейчас закрыта.');
    return tr('Не вышло: {0}', [e.message]);
  }

  Future<void> _reset() async {
    final e = _email.text.trim();
    if (!_emailRe.hasMatch(e)) {
      setState(() => _error = tr('Впиши почту, на неё пришлю ссылку для сброса.'));
      return;
    }
    setState(() => _busy = true);
    try {
      // В приложении ссылка из письма открывает само приложение, на сайте — сайт
      await supa.auth.resetPasswordForEmail(e, redirectTo: kIsWeb ? _redirect : _appRedirect);
    } catch (_) {/* не палим, есть ли такой аккаунт */}
    if (mounted) {
      setState(() {
        _busy = false;
        _error = null;
        _info = tr('Если такой аккаунт есть — письмо для сброса пароля уже летит.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: Aurora(intensity: 0.8)),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  const Center(child: KoreshOrb(size: 92)),
                  const SizedBox(height: 18),
                  Text(tr('Кореш с района'), textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(_signup ? tr('Заводи аккаунт — и погнали') : tr('С возвращением, брат'),
                      textAlign: TextAlign.center, style: TextStyle(color: k.muted, fontSize: 16)),
                  const SizedBox(height: 26),
                  _social(
                      'google',
                      'Google',
                      const Text('G', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF4285F4))),
                      dark ? const Color(0xFF1C1C1E) : Colors.white,
                      dark ? Colors.white : Colors.black,
                      OAuthProvider.google),
                  _social('github', 'GitHub', const Icon(Icons.code, size: 22), const Color(0xFF24292F), Colors.white,
                      OAuthProvider.github),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(children: [
                      Expanded(child: Divider(color: k.muted.withValues(alpha: 0.3))),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(tr('или по почте'), style: TextStyle(color: k.muted, fontSize: 13)),
                      ),
                      Expanded(child: Divider(color: k.muted.withValues(alpha: 0.3))),
                    ]),
                  ),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                    maxLength: 254,
                    decoration: InputDecoration(hintText: tr('Почта'), counterText: '', prefixIcon: Icon(Icons.mail_outline)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    autofillHints: [_signup ? AutofillHints.newPassword : AutofillHints.password],
                    maxLength: 72,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: tr('Пароль'),
                      counterText: '',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                  ),
                  if (_signup)
                    CheckboxListTile(
                      value: _agree,
                      onChanged: (v) => setState(() => _agree = v ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      activeColor: kAccent,
                      title: Wrap(children: [
                        Text(tr('Мне есть 18, я принимаю ')),
                        GestureDetector(
                          onTap: () => openLegal(context, LegalDoc.terms),
                          child: Text(tr('условия'), style: TextStyle(color: kOrange)),
                        ),
                        Text(tr(' и ')),
                        GestureDetector(
                          onTap: () => openLegal(context, LegalDoc.privacy),
                          child: Text(tr('политику конфиденциальности'), style: TextStyle(color: kOrange)),
                        ),
                      ]),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_error!, style: const TextStyle(color: kDanger)),
                    ),
                  if (_info != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_info!, style: TextStyle(color: kAccent)),
                    ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: kOnAccent))
                        : Text(_signup ? tr('Создать аккаунт') : tr('Войти')),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() {
                          _signup = !_signup;
                          _error = null;
                          _info = null;
                        }),
                    child: Text(_signup ? tr('Уже есть аккаунт? Войти') : tr('Нет аккаунта? Зарегистрироваться')),
                  ),
                  if (!_signup)
                    TextButton(onPressed: _busy ? null : _reset, child: Text(tr('Забыл пароль'), style: TextStyle(color: k.muted))),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr('Входя через Google или GitHub, ты подтверждаешь, что тебе есть 18, и принимаешь условия и политику конфиденциальности.'),
                        textAlign: TextAlign.center, style: TextStyle(color: k.muted, fontSize: 12)),
                  ),
                  const SizedBox(height: 24),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const OrvenaLogo(size: 18),
                    const SizedBox(width: 8),
                    Text('ORVENA DIGITAL', style: TextStyle(fontSize: 11, letterSpacing: 2.5, color: k.muted)),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
