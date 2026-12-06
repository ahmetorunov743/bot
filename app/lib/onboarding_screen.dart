import 'package:flutter/material.dart';

import 'chat_screen.dart';
import 'main.dart';
import 'theme.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _name = TextEditingController();
  bool _mat = true;
  bool _adult = false;
  bool _saving = false;

  Future<void> _go() async {
    final name = _name.text.trim();
    if (name.isEmpty || !_adult) return;
    setState(() => _saving = true);
    try {
      await supa.from('profiles').upsert({'id': supa.auth.currentUser!.id, 'name': name, 'mat': _mat});
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const ChatScreen()));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не сохранилось, попробуй ещё')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ok = _name.text.trim().isNotEmpty && _adult && !_saving;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 40),
            const Text('🤙', style: TextStyle(fontSize: 64), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            const Text('Здарова!', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text('Я Кореш с района. Перетрём за жизнь, подскажу, поддержу, подколю.\nКак тебя звать?',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 16), textAlign: TextAlign.center),
            const SizedBox(height: 28),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(hintText: 'Твоё имя или погоняло'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              value: _mat,
              onChanged: (v) => setState(() => _mat = v),
              activeThumbColor: kAccent,
              title: const Text('Можно с матом'),
              subtitle: const Text('Выключи, если хочешь культурно'),
            ),
            CheckboxListTile(
              value: _adult,
              onChanged: (v) => setState(() => _adult = v ?? false),
              activeColor: kAccent,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Мне есть 18 лет'),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: ok ? _go : null,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: _saving
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Погнали', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 16),
            Text('Кореш — это ИИ. Он может ошибаться, а по серьёзным вопросам (здоровье, право, деньги) иди к спецу.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 12), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
