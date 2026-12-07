import 'package:flutter/material.dart';

import 'main.dart';
import 'theme.dart';
import 'visuals.dart';

/// Знакомство после регистрации: имя и мат. Возраст 18+ уже подтверждён при регистрации.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _name = TextEditingController();
  bool _mat = true;
  bool _saving = false;

  /// Имя уходит в системный промпт — чистим переносы и режем длину
  static String cleanName(String s) => s.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim().characters.take(40).toString();

  Future<void> _go() async {
    final name = cleanName(_name.text);
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      await supa.from('profiles').upsert({'id': supa.auth.currentUser!.id, 'name': name, 'mat': _mat});
      widget.onDone();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не сохранилось, попробуй ещё')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final ok = _name.text.trim().isNotEmpty && !_saving;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: Aurora(intensity: 0.7)),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  const Center(child: KoreshOrb(size: 84)),
                  const SizedBox(height: 16),
                  const Text('Здарова!', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text('Я Кореш с района. Перетрём за жизнь, подскажу, поддержу, подколю.\nКак тебя звать?',
                      style: TextStyle(color: k.muted, fontSize: 16), textAlign: TextAlign.center),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _name,
                    maxLength: 40,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(hintText: 'Твоё имя или погоняло', counterText: ''),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _go(),
                  ),
                  const SizedBox(height: 16),
                  IosSection(children: [
                    SwitchListTile(
                      value: _mat,
                      onChanged: (v) => setState(() => _mat = v),
                      title: const Text('Можно с матом'),
                      subtitle: const Text('Выключи, если хочешь культурно'),
                    ),
                  ]),
                  FilledButton(
                    onPressed: ok ? _go : null,
                    child: _saving
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Text('Погнали'),
                  ),
                  const SizedBox(height: 16),
                  Text('Кореш — это ИИ. Он может ошибаться, а по серьёзным вопросам (здоровье, право, деньги) иди к спецу.',
                      style: TextStyle(color: k.muted, fontSize: 12), textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
