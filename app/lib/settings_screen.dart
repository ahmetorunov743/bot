import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'main.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _name = TextEditingController();
  bool _mat = true;
  bool _loaded = false;

  String get _uid => supa.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    supa.from('profiles').select('name, mat').eq('id', _uid).single().then((p) {
      if (!mounted) return;
      setState(() {
        _name.text = (p['name'] as String?) ?? '';
        _mat = p['mat'] as bool;
        _loaded = true;
      });
    });
  }

  Future<void> _save() async {
    await supa.from('profiles').update({'name': _name.text.trim(), 'mat': _mat}).eq('id', _uid);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сохранил 👌')));
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Стереть переписку?'),
        content: const Text('Все сообщения удалятся насовсем.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Не')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Стереть')),
        ],
      ),
    );
    if (ok != true) return;
    await supa.from('conversations').delete().eq('user_id', _uid); // сообщения удалятся каскадом
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              TextField(controller: _name, decoration: const InputDecoration(hintText: 'Как тебя звать')),
              SwitchListTile(
                value: _mat,
                activeThumbColor: kAccent,
                onChanged: (v) => setState(() => _mat = v),
                title: const Text('Можно с матом'),
              ),
              FilledButton(onPressed: _save, child: const Text('Сохранить')),
              const Divider(height: 40),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text('Стереть переписку'),
                onTap: _clear,
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Политика конфиденциальности'),
                onTap: () => launchUrl(Uri.parse(privacyPolicyUrl), mode: LaunchMode.externalApplication),
              ),
            ]),
    );
  }
}
