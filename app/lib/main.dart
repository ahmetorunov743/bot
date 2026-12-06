import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'chat_screen.dart';
import 'onboarding_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
  runApp(const KoreshApp());
}

final supa = Supabase.instance.client;

class KoreshApp extends StatelessWidget {
  const KoreshApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Кореш с района',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const StartGate(),
    );
  }
}

/// Логинит анонимно и решает: знакомство или сразу чат.
class StartGate extends StatefulWidget {
  const StartGate({super.key});

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  late Future<bool> _ready = _init();

  Future<bool> _init() async {
    if (supa.auth.currentSession == null) {
      await supa.auth.signInAnonymously().timeout(const Duration(seconds: 20));
    }
    final uid = supa.auth.currentUser!.id;
    final profile = await supa.from('profiles').select('name').eq('id', uid).maybeSingle();
    return profile != null && (profile['name'] as String?)?.isNotEmpty == true;
  }

  /// Честно говорим, что сломалось, а не всегда «нет интернета»
  String _explain(Object e) {
    final es = e.toString();
    if (e is TimeoutException || es.contains('SocketException') || es.contains('ClientException') || es.contains('Failed to fetch')) {
      return 'Нет связи с сервером 😕\nПроверь интернет или VPN и жми «Ещё раз».';
    }
    if (e is AuthException) {
      if (e.code == 'anonymous_provider_disabled' || e.message.contains('nonymous')) {
        return 'Сервер ещё не настроен: на нём выключен вход для новых юзеров.\nХозяину приложения: Supabase → Authentication → включить Anonymous sign-ins.';
      }
      if (e.statusCode == '429') return 'Слишком много попыток входа. Подожди минут 10.';
      return 'Сервер не пустил: ${e.message}';
    }
    return 'Что-то пошло не так:\n$e';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _ready,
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
                    onPressed: () => setState(() => _ready = _init()),
                    child: const Text('Ещё раз'),
                  ),
                ]),
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        return snap.data! ? const ChatScreen() : const OnboardingScreen();
      },
    );
  }
}
