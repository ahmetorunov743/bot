// Этап 6.2: плагин «Почта» — подключение ящика (IMAP/SMTP), вкл/выкл, отключение.
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';
import 'info_button.dart';
import 'main.dart';
import 'theme.dart';

class EmailPluginTile extends StatefulWidget {
  const EmailPluginTile({super.key, required this.pro});
  final bool pro;

  @override
  State<EmailPluginTile> createState() => _EmailPluginTileState();
}

class _EmailPluginTileState extends State<EmailPluginTile> {
  bool _loading = true, _busy = false, _connected = false, _enabled = false, _canSend = false;
  String? _email;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supa.functions.invoke('email', body: {'action': 'status'});
      final d = Map<String, dynamic>.from(r.data as Map);
      if (!mounted) return;
      setState(() {
        _connected = d['connected'] == true;
        _enabled = d['enabled'] == true;
        _canSend = d['can_send'] == true;
        _email = d['email'] as String?;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _toggle(bool v) async {
    setState(() => _enabled = v);
    try {
      await supa.from('user_plugins').upsert({'user_id': supa.auth.currentUser!.id, 'plugin': 'email', 'enabled': v});
    } catch (_) {
      setState(() => _enabled = !v);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await supa.functions.invoke('email', body: {'action': 'disconnect'});
      await _load();
      _snack(tr('Почта отключена, пароль удалён'));
    } catch (_) {
      _snack(tr('Не получилось отключить'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ConnectSheet(),
    );
    if (ok == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        leading: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: const Color(0xFFEA4335), borderRadius: BorderRadius.circular(7)),
          child: const Icon(Icons.mail_rounded, size: 18, color: Colors.white),
        ),
        title: Row(children: [
          Flexible(child: Text(tr('Почта'))),
          InfoButton(tr('Почта'),
              tr('Kimaro читает твою почту, находит нужные письма и готовит ответы. Письмо уходит только после твоего «да».'),
              size: 18),
        ]),
        subtitle: Text(
          _loading
              ? '…'
              : _connected
                  ? '${_email ?? ''}${_canSend ? '' : ' · ${tr('только чтение')}'}'
                  : tr('Не подключена'),
          style: TextStyle(color: k.muted),
          overflow: TextOverflow.ellipsis,
        ),
        trailing: !widget.pro
            ? Icon(Icons.lock_outline, color: k.muted)
            : _connected
                ? Switch(value: _enabled, onChanged: _busy ? null : _toggle)
                : FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(110, 36)),
                    onPressed: (_busy || _loading) ? null : _connect,
                    child: Text(tr('Подключить'), style: const TextStyle(fontSize: 14)),
                  ),
      ),
      if (_connected && widget.pro)
        IosTile(icon: Icons.link_off, color: Colors.redAccent, title: tr('Отключить почту'), danger: true, onTap: _busy ? null : _disconnect),
    ]);
  }
}

class _Prov {
  const _Prov(this.id, this.name, this.help, {this.readOnly = false});
  final String id, name;
  final String? help;
  final bool readOnly;
}

const _provs = [
  _Prov('gmail', 'Gmail', 'https://myaccount.google.com/apppasswords'),
  _Prov('yandex', 'Яндекс', 'https://id.yandex.ru/security/app-passwords'),
  _Prov('mailru', 'Mail.ru', 'https://account.mail.ru/user/2-step-auth/passwords'),
  _Prov('zoho', 'Zoho', 'https://accounts.zoho.com/home#security/app_password'),
  _Prov('icloud', 'iCloud', 'https://account.apple.com', readOnly: true),
  _Prov('outlook', 'Outlook', null, readOnly: true),
  _Prov('custom', '', null),
];

class _ConnectSheet extends StatefulWidget {
  const _ConnectSheet();

  @override
  State<_ConnectSheet> createState() => _ConnectSheetState();
}

class _ConnectSheetState extends State<_ConnectSheet> {
  _Prov _p = _provs.first;
  final _email = TextEditingController(), _pass = TextEditingController(), _imap = TextEditingController(), _smtp = TextEditingController();
  bool _busy = false, _hide = true;
  String? _err;

  @override
  void dispose() {
    for (final c in [_email, _pass, _imap, _smtp]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await supa.functions.invoke('email', body: {
        'action': 'connect',
        'provider': _p.id,
        'email': _email.text.trim(),
        'password': _pass.text,
        if (_p.id == 'custom') 'imap_host': _imap.text.trim(),
        if (_p.id == 'custom') 'smtp_host': _smtp.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on FunctionException catch (e) {
      final d = e.details;
      setState(() => _err = d is Map && d['reply'] is String ? d['reply'] as String : tr('Не получилось подключить'));
    } catch (_) {
      setState(() => _err = tr('Не получилось подключить'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Подключить почту'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in _provs)
              ChoiceChip(
                label: Text(p.id == 'custom' ? tr('Другой') : p.name),
                selected: _p.id == p.id,
                onSelected: (_) => setState(() => _p = p),
              ),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('Адрес почты'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pass,
            obscureText: _hide,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: tr('Пароль приложения'),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(icon: Icon(_hide ? Icons.visibility : Icons.visibility_off), onPressed: () => setState(() => _hide = !_hide)),
            ),
          ),
          if (_p.id == 'custom') ...[
            const SizedBox(height: 10),
            TextField(controller: _imap, autocorrect: false, decoration: InputDecoration(labelText: tr('IMAP-сервер (порт 993)'), hintText: 'imap.example.com', border: const OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: _smtp, autocorrect: false, decoration: InputDecoration(labelText: tr('SMTP-сервер (порт 465)'), hintText: 'smtp.example.com', border: const OutlineInputBorder())),
          ],
          const SizedBox(height: 10),
          Text(
            tr('Нужен не обычный пароль, а «пароль приложения» — его создают в настройках безопасности почты. Пароль хранится зашифрованным, его видит только сервер Kimaro.'),
            style: TextStyle(color: k.muted, fontSize: 13),
          ),
          if (_p.readOnly) ...[
            const SizedBox(height: 6),
            Text(tr('У этой почты Kimaro сможет только читать письма, отправка недоступна.'), style: const TextStyle(color: Color(0xFFFF9500), fontSize: 13)),
          ],
          if (_p.help != null)
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => launchUrl(Uri.parse(_p.help!), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(tr('Где взять пароль приложения')),
            ),
          if (_err != null) ...[
            const SizedBox(height: 6),
            Text(_err!, style: const TextStyle(color: Colors.redAccent)),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _go,
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(tr('Подключить')),
            ),
          ),
        ]),
      ),
    );
  }
}
