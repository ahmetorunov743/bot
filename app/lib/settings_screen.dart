import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'billing.dart';
import 'business_screen.dart';
import 'config.dart';
import 'legal.dart';
import 'main.dart';
import 'plugin_actions.dart';
import 'plugins_screen.dart';
import 'subscription_screen.dart';
import 'support.dart';
import 'theme.dart';
import 'tts_player.dart';
import 'visuals.dart';
import 'i18n.dart';

/// Возвращает true, если переписку стёрли (чату надо перезагрузиться).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _name = TextEditingController();
  bool _mat = false;
  bool _pacan = false;
  bool _fun = false;
  bool _loaded = false;
  bool _cleared = false;
  String _voice = 'm_low';
  String _modelPref = 'best';
  bool _paid = false;
  String _plan = 'free';
  static const _showVoicePicker = false;
  String? _sampleLoading;
  String? _samplePlaying;
  final _player = PcmPlayer();

  static List<(String, String, IconData)> get _voices => [
    ('m_low', tr('Мужской низкий'), Icons.man),
    ('m_high', tr('Мужской высокий'), Icons.man_2),
    ('f_low', tr('Женский низкий'), Icons.woman),
    ('f_high', tr('Женский высокий'), Icons.woman_2),
  ];

  User get _user => supa.auth.currentUser!;

  @override
  void initState() {
    super.initState();
    supa
        .from('profiles')
        .select('name, mat, style_pacan, style_fun, voice, model_pref, plan, plan_until, is_premium')
        .eq('id', _user.id)
        .maybeSingle()
        .then((p) {
      if (!mounted) return;
      var plan = (p?['plan'] as String?) ?? 'free';
      final until = DateTime.tryParse((p?['plan_until'] as String?) ?? '');
      if (until != null && until.isBefore(DateTime.now())) plan = 'free';
      if (plan == 'free' && p?['is_premium'] == true) plan = 'pro';
      if (plan == 'free') {
        // Режим запуска: у всех минимум Plus
        Billing.loadState().then((b) {
          if (mounted && b.effective != 'free') setState(() { _plan = b.effective; _paid = true; });
        });
      }
      setState(() {
        _name.text = (p?['name'] as String?) ?? '';
        _mat = (p?['mat'] as bool?) ?? false;
        _pacan = (p?['style_pacan'] as bool?) ?? false;
        _fun = (p?['style_fun'] as bool?) ?? false;
        _voice = (p?['voice'] as String?) ?? 'm_low';
        _modelPref = (p?['model_pref'] as String?) ?? 'best';
        _paid = plan != 'free';
        _plan = plan;
        _loaded = true;
      });
    }).catchError((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _saveName() async {
    final n = OnboardingScreenCleaner.clean(_name.text);
    if (n.isEmpty) return;
    try {
      await supa.from('profiles').update({'name': n}).eq('id', _user.id);
      _snack(tr('Сохранил 👌'));
    } catch (_) {
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _setStyle(String col, bool v, void Function(bool) apply) async {
    setState(() => apply(v));
    try {
      await supa.from('profiles').update({col: v}).eq('id', _user.id);
    } catch (_) {
      setState(() => apply(!v));
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _pickLang() async {
    final code = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in kLangs.entries)
            ListTile(
              title: Text(e.value),
              trailing: e.key == appLang.value ? Icon(Icons.check, color: kAccent) : null,
              onTap: () => Navigator.of(c).pop(e.key),
            ),
        ]),
      ),
    );
    if (code == null || code == appLang.value) return;
    try {
      await supa.from('profiles').update({'lang': code}).eq('id', _user.id);
    } catch (_) {}
    await setLang(code);
  }

  @override
  void dispose() {
    _player.stop();
    _name.dispose();
    super.dispose();
  }

  Future<void> _setVoice(String v) async {
    final old = _voice;
    setState(() => _voice = v);
    try {
      await supa.from('profiles').update({'voice': v}).eq('id', _user.id);
    } catch (_) {
      if (mounted) setState(() => _voice = old);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _setModel(String v) async {
    final old = _modelPref;
    setState(() => _modelPref = v);
    try {
      await supa.from('profiles').update({'model_pref': v}).eq('id', _user.id);
    } catch (_) {
      if (mounted) setState(() => _modelPref = old);
      _snack(tr('Не сохранилось'));
    }
  }

  Future<void> _sample(String v) async {
    if (_samplePlaying == v || _sampleLoading == v) {
      await _player.stop();
      if (mounted) setState(() => _samplePlaying = _sampleLoading = null);
      return;
    }
    await _player.stop();
    setState(() {
      _samplePlaying = null;
      _sampleLoading = v;
    });
    try {
      final res = await supa.functions.invoke('tts', body: {'sample': v, 'lang': appLang.value}).timeout(const Duration(seconds: 30));
      final d = res.data as Map;
      if (!mounted || _sampleLoading != v) return;
      setState(() {
        _sampleLoading = null;
        _samplePlaying = v;
      });
      await _player.play(base64Decode(d['audio'] as String), (d['rate'] as num?)?.toInt() ?? 24000);
    } catch (_) {
      if (mounted && _sampleLoading == v) _snack(tr('Образец щас недоступен, попробуй позже'));
    }
    if (mounted && (_samplePlaying == v || _sampleLoading == v)) {
      setState(() => _samplePlaying = _sampleLoading = null);
    }
  }

  Widget _voiceTile((String, String, IconData) v) {
    final (key, title, icon) = v;
    final loading = _sampleLoading == key;
    final playing = _samplePlaying == key;
    return ListTile(
      leading: Icon(_voice == key ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: _voice == key ? kAccent : null),
      title: Text(title),
      onTap: () => _setVoice(key),
      trailing: TextButton.icon(
        onPressed: () => _sample(key),
        icon: loading
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
        label: Text(playing ? tr('Стоп') : tr('Прослушать')),
      ),
    );
  }

  /// Модели по тарифам — тот же список, что на сервере (chat/models.ts). Первая — по умолчанию.
  static const _planModels = <String, List<String>>{
    'free': ['nemo'],
    'plus': ['mini', 'sonnet'],
    'pro': ['nemotron', 'sonnet', 'opus'],
    'business_director': ['nova', 'opus'],
    'business_member': ['nemotron'],
  };

  (String, String, IconData) _modelInfo(String k) => switch (k) {
        'nemo' => ('Mistral Nemo', tr('Быстрая модель для каждого дня'), Icons.bolt),
        'mini' => ('GPT-4o mini', tr('Быстрая и экономная'), Icons.bolt),
        'nemotron' => ('NVIDIA Nemotron 3 Ultra', tr('Быстрая'), Icons.bolt),
        'nova' => ('Amazon Nova 2 Lite', tr('Быстрая и экономная'), Icons.bolt),
        'sonnet' => ('Claude Sonnet 5.5', tr('Умная, для большинства задач'), Icons.auto_awesome),
        'opus' => ('Claude Opus 5.5', tr('Самая умная — для сложных задач'), Icons.workspace_premium),
        _ => (k, '', Icons.memory),
      };

  Widget _modelPicker() {
    final list = _planModels[_plan] ?? _planModels['free']!;
    final current = list.contains(_modelPref) ? _modelPref : list.first;
    return Column(
      children: [
        for (final k in list)
          Builder(builder: (_) {
            final m = _modelInfo(k);
            return ListTile(
              leading: Icon(m.$3),
              title: Text(m.$1),
              subtitle: Text(k == list.first && list.length > 1 ? '${m.$2} · ${tr('по умолчанию')}' : m.$2),
              trailing: current == k ? Icon(Icons.check_circle, color: kAccent) : null,
              selected: current == k,
              onTap: list.length > 1 ? () => _setModel(k) : null,
            );
          }),
        if (_plan == 'free' || _plan == 'plus')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              _plan == 'free'
                  ? tr('Claude Sonnet и GPT-4o mini — в Plus. Claude Opus и Kimaro Код — в Pro.')
                  : tr('Claude Opus, Kimaro Код и плагины — в Pro.'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
      ],
    );
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes, style: const TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clear() async {
    if (!await _confirm(tr('Стереть переписку?'), tr('Все чаты и сообщения удалятся насовсем.'), tr('Стереть'))) return;
    try {
      await supa.from('conversations').delete().eq('user_id', _user.id); // сообщения удалятся каскадом
      _cleared = true;
      _snack(tr('Переписка стёрта'));
    } catch (_) {
      _snack(tr('Не получилось, попробуй ещё раз'));
    }
  }

  Future<void> _logout() async {
    if (!await _confirm(tr('Выйти из аккаунта?'), tr('Переписка останется в аккаунте — зайдёшь снова и всё будет на месте.'), tr('Выйти'))) return;
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await supa.auth.signOut();
  }

  Future<void> _deleteAccount() async {
    if (!await _confirm(tr('Удалить аккаунт?'),
        tr('Удалится аккаунт, все чаты, заметки Кореша о тебе и подключённые плагины. Это нельзя отменить.'), tr('Удалить навсегда'))) {
      return;
    }
    try {
      await supa.functions.invoke('account', body: {'action': 'delete'});
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      await supa.auth.signOut();
    } catch (_) {
      _snack(tr('Не получилось удалить. Попробуй позже.'));
    }
  }

  /// 8 цветовых тем: кружки, выбранный — с галочкой
  Widget _palettePicker() {
    return ValueListenableBuilder<KPalette>(
      valueListenable: palette,
      builder: (_, cur, __) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Цвет: {0}', [tr(cur.name)]), style: TextStyle(color: KColors.of(context).muted, fontSize: 13)),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (final p in kPalettes)
              Semantics(
                button: true,
                selected: p.id == cur.id,
                label: tr(p.name),
                child: GestureDetector(
                  onTap: () => setPalette(p),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [p.accent, p.second], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      border: Border.all(color: p.id == cur.id ? Theme.of(context).colorScheme.onSurface : Colors.transparent, width: 2.5),
                    ),
                    child: p.id == cur.id ? Icon(Icons.check, size: 20, color: p.accent.computeLuminance() > 0.35 ? Colors.black : Colors.white) : null,
                  ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _themePicker() {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, __) => Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: ThemeMode.system, label: Text(tr('Системная')), icon: Icon(Icons.brightness_auto_outlined)),
              ButtonSegment(value: ThemeMode.light, label: Text(tr('Светлая')), icon: Icon(Icons.light_mode_outlined)),
              ButtonSegment(value: ThemeMode.dark, label: Text(tr('Тёмная')), icon: Icon(Icons.dark_mode_outlined)),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setThemeMode(s.first),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_cleared);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Настройки'), style: TextStyle(fontWeight: FontWeight.w600)),
          leading: IconButton(icon: const Icon(Icons.arrow_back_ios_new), onPressed: () => Navigator.of(context).pop(_cleared)),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.only(top: 8), children: [
                IosSection(header: tr('Профиль'), children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: kAccent,
                      foregroundColor: kOnAccent,
                      child: Text(_name.text.isEmpty ? '🤙' : _name.text.characters.first.toUpperCase()),
                    ),
                    title: TextField(
                      controller: _name,
                      maxLength: 40,
                      decoration: InputDecoration(
                          hintText: tr('Как тебя звать'), counterText: '', filled: false, isDense: true, contentPadding: EdgeInsets.zero),
                      onSubmitted: (_) => _saveName(),
                    ),
                    subtitle: Text(_user.email ?? '', style: TextStyle(color: k.muted)),
                    trailing: TextButton(onPressed: _saveName, child: Text(tr('Сохранить'))),
                  ),
                ]),
                IosSection(header: tr('Подписка'), children: [
                  IosTile(
                    icon: Icons.workspace_premium,
                    color: kAccent,
                    title: tr('Подписка: Free, Plus, Pro'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
                  ),
                ]),
                IosSection(header: tr('Общение'), footer: tr('По умолчанию Kimaro — вежливый ассистент. На серьёзные темы он всегда отвечает серьёзно.'), children: [
                  SwitchListTile(
                    value: _pacan,
                    onChanged: (v) => _setStyle('style_pacan', v, (x) => _pacan = x),
                    secondary: _icon(Icons.sports_mma, const Color(0xFF5856D6)),
                    title: Text(tr('Режим «Пацан»')),
                    subtitle: Text(tr('Общается по-свойски, на «ты», как друг')),
                  ),
                  SwitchListTile(
                    value: _mat,
                    onChanged: (v) => _setStyle('mat', v, (x) => _mat = x),
                    secondary: _icon(Icons.local_fire_department, kOrange),
                    title: Text(tr('Режим «Грубый» (18+)')),
                    subtitle: Text(tr('Можно с матом и подколами')),
                  ),
                  SwitchListTile(
                    value: _fun,
                    onChanged: (v) => _setStyle('style_fun', v, (x) => _fun = x),
                    secondary: _icon(Icons.celebration, const Color(0xFFFF2D55)),
                    title: Text(tr('Режим «Весёлый»')),
                    subtitle: Text(tr('Больше шуток и лёгкости')),
                  ),
                  IosTile(
                    icon: Icons.apartment,
                    color: const Color(0xFF16223D),
                    title: tr('Бизнес'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BusinessScreen())),
                  ),
                  IosTile(
                    icon: Icons.extension,
                    color: const Color(0xFF5856D6),
                    title: tr('Плагины'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PluginsScreen())),
                  ),
                  IosTile(
                    icon: Icons.history,
                    color: const Color(0xFF8E8E93),
                    title: tr('Журнал действий'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ActionsJournalScreen())),
                  ),
                ]),
                // Выбор голоса пока скрыт (вернём позже) — голос по умолчанию
                if (_showVoicePicker) IosSection(
                  header: tr('Голос Кореша'),
                  footer: _paid
                      ? tr('Этим голосом Кореш читает ответы и говорит в звонке. Озвучка — ElevenLabs.')
                      : tr('Этим голосом Кореш читает ответы и говорит в звонке. На Free голос от Gemini, премиальный ElevenLabs — в Plus и Pro.'),
                  children: [for (final v in _voices) _voiceTile(v)],
                ),
                IosSection(
                  header: tr('Модель ИИ'),
                  footer: tr('Kimaro помнит тебя и говорит в твоём стиле на любой модели.'),
                  children: [_modelPicker()],
                ),
                IosSection(header: tr('Оформление'), children: [
                  _themePicker(),
                  _palettePicker(),
                  IosTile(
                    icon: Icons.language,
                    color: const Color(0xFF007AFF),
                    title: '${tr('Язык')} · ${kLangs[appLang.value]}',
                    onTap: _pickLang,
                  ),
                ]),
                IosSection(header: tr('Помощь'), children: [
                  IosTile(icon: Icons.support_agent, color: const Color(0xFF30B0C7), title: tr('Техподдержка'),
                      onTap: () => showSupportSheet(context)),
                ]),
                IosSection(header: tr('Документы'), children: [
                  IosTile(icon: Icons.privacy_tip, color: const Color(0xFF34C759), title: tr('Политика конфиденциальности'),
                      onTap: () => openLegal(context, LegalDoc.privacy)),
                  IosTile(icon: Icons.description, color: const Color(0xFF007AFF), title: tr('Условия использования'),
                      onTap: () => openLegal(context, LegalDoc.terms)),
                  IosTile(icon: Icons.business, color: const Color(0xFF16223D), title: tr('О компании'),
                      onTap: () => openLegal(context, LegalDoc.about)),
                ]),
                IosSection(header: tr('Данные'), children: [
                  IosTile(icon: Icons.delete_sweep, color: Colors.orange, title: tr('Стереть переписку'), onTap: _clear),
                  IosTile(icon: Icons.logout, color: Colors.grey, title: tr('Выйти из аккаунта'), onTap: _logout),
                  IosTile(icon: Icons.person_remove, color: Colors.redAccent, title: tr('Удалить аккаунт'), danger: true, onTap: _deleteAccount),
                ]),
                const SizedBox(height: 8),
                Center(
                  child: Column(children: [
                    const OrvenaLogo(size: 26),
                    const SizedBox(height: 8),
                    Text(tr('Кореш с района'), style: TextStyle(color: k.muted, fontWeight: FontWeight.w600)),
                    Text(tr('{0}-версия {1}', [appChannel, appVersion]), style: TextStyle(color: k.muted, fontSize: 13)),
                    Text('© 2026 Orvena Digital', style: TextStyle(color: k.muted, fontSize: 12)),
                    const SizedBox(height: 32),
                  ]),
                ),
              ]),
      ),
    );
  }

  Widget _icon(IconData i, Color c) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(7)),
        child: Icon(i, size: 18, color: Colors.white),
      );
}

/// Та же чистка имени, что и при знакомстве
class OnboardingScreenCleaner {
  static String clean(String s) => s.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim().characters.take(40).toString();
}
