import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'legal.dart';
import 'main.dart';
import 'theme.dart';
import 'visuals.dart';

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
  static const _redirect = 'https://ahmetorunov743.github.io/bot/';

  String? _validate() {
    final e = _email.text.trim();
    if (!_emailRe.hasMatch(e) || e.length > 254) return 'Проверь почту, брат — что-то не то.';
    if (_pass.text.length < 8) return 'Пароль минимум 8 символов.';
    if (_pass.text.length > 72) return 'Пароль слишком длинный (макс. 72).';
    if (_signup && !RegExp(r'(?=.*[A-Za-zА-Яа-я])(?=.*\d)').hasMatch(_pass.text)) {
      return 'В пароле нужны и буквы, и цифры.';
    }
    if (_signup && !_agree) return 'Нужно принять условия и политику.';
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
          emailRedirectTo: kIsWeb ? _redirect : null,
        );
        if (res.session == null) {
          setState(() => _info = 'Отправил письмо на ${_email.text.trim()}. Подтверди почту и заходи.');
        }
      } else {
        await supa.auth.signInWithPassword(email: _email.text.trim(), password: _pass.text);
      }
      // дальше StartGate сам увидит сессию
    } on AuthException catch (e) {
      setState(() => _error = _explain(e));
    } catch (_) {
      setState(() => _error = 'Нет связи с сервером. Проверь интернет.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _explain(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login')) return 'Неверная почта или пароль.'; // не говорим, что именно — чтобы не палить аккаунты
    if (m.contains('not confirmed')) return 'Почта не подтверждена. Глянь письмо (и папку «Спам»).';
    if (m.contains('already registered') || m.contains('already been registered')) return 'Такая почта уже есть. Жми «Войти».';
    if (m.contains('weak') || m.contains('pwned') || m.contains('leaked')) return 'Пароль слишком простой или уже где-то утёк. Придумай другой.';
    if (e.statusCode == '429' || m.contains('rate limit')) return 'Слишком много попыток. Подожди пару минут.';
    if (m.contains('signups not allowed')) return 'Регистрация сейчас закрыта.';
    return 'Не вышло: ${e.message}';
  }

  Future<void> _reset() async {
    final e = _email.text.trim();
    if (!_emailRe.hasMatch(e)) {
      setState(() => _error = 'Впиши почту, на неё пришлю ссылку для сброса.');
      return;
    }
    setState(() => _busy = true);
    try {
      await supa.auth.resetPasswordForEmail(e, redirectTo: kIsWeb ? _redirect : null);
    } catch (_) {/* не палим, есть ли такой аккаунт */}
    if (mounted) {
      setState(() {
        _busy = false;
        _error = null;
        _info = 'Если такой аккаунт есть — письмо для сброса пароля уже летит.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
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
                  const Text('Кореш с района', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(_signup ? 'Заводи аккаунт — и погнали' : 'С возвращением, брат',
                      textAlign: TextAlign.center, style: TextStyle(color: k.muted, fontSize: 16)),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                    maxLength: 254,
                    decoration: const InputDecoration(hintText: 'Почта', counterText: '', prefixIcon: Icon(Icons.mail_outline)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    autofillHints: [_signup ? AutofillHints.newPassword : AutofillHints.password],
                    maxLength: 72,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: 'Пароль',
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
                        const Text('Мне есть 18, я принимаю '),
                        GestureDetector(
                          onTap: () => openLegal(context, LegalDoc.terms),
                          child: const Text('условия', style: TextStyle(color: kOrange)),
                        ),
                        const Text(' и '),
                        GestureDetector(
                          onTap: () => openLegal(context, LegalDoc.privacy),
                          child: const Text('политику конфиденциальности', style: TextStyle(color: kOrange)),
                        ),
                      ]),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                    ),
                  if (_info != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_info!, style: const TextStyle(color: kAccent)),
                    ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : Text(_signup ? 'Создать аккаунт' : 'Войти'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() {
                          _signup = !_signup;
                          _error = null;
                          _info = null;
                        }),
                    child: Text(_signup ? 'Уже есть аккаунт? Войти' : 'Нет аккаунта? Зарегистрироваться'),
                  ),
                  if (!_signup)
                    TextButton(onPressed: _busy ? null : _reset, child: Text('Забыл пароль', style: TextStyle(color: k.muted))),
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
