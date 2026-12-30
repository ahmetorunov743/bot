import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'i18n.dart';
import 'theme.dart';

/// Новый пароль после перехода по ссылке «Сбросить пароль» из письма.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({super.key});

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _p1.dispose();
    _p2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final a = _p1.text, b = _p2.text;
    if (a.length < 8) return setState(() => _error = tr('Пароль — минимум 8 символов.'));
    if (a != b) return setState(() => _error = tr('Пароли не совпадают.'));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.updateUser(UserAttributes(password: a));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Пароль обновлён. Ты в аккаунте.'))));
      Navigator.of(context).pop();
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      setState(() => _error = m.contains('weak') || m.contains('pwned') || m.contains('leaked')
          ? tr('Пароль слишком простой или уже где-то утёк. Придумай другой.')
          : m.contains('same') || m.contains('different')
              ? tr('Новый пароль должен отличаться от старого.')
              : tr('Не вышло: {0}', [e.message]));
    } catch (_) {
      setState(() => _error = tr('Нет связи с сервером. Проверь интернет.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    InputDecoration deco(String label) => InputDecoration(
          labelText: label,
          suffixIcon: IconButton(
            icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            onPressed: () => setState(() => _hide = !_hide),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(tr('Новый пароль'), style: const TextStyle(fontWeight: FontWeight.w600))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(padding: const EdgeInsets.all(20), shrinkWrap: true, children: [
            Text(tr('Придумай новый пароль для входа.'), style: TextStyle(color: k.muted, fontSize: 15)),
            const SizedBox(height: 18),
            TextField(
              controller: _p1,
              obscureText: _hide,
              autofillHints: const [AutofillHints.newPassword],
              decoration: deco(tr('Новый пароль')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _p2,
              obscureText: _hide,
              autofillHints: const [AutofillHints.newPassword],
              decoration: deco(tr('Повтори пароль')),
              onSubmitted: (_) => _save(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: kDanger)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(tr('Сохранить пароль')),
            ),
          ]),
        ),
      ),
    );
  }
}
