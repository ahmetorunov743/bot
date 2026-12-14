// Вложения: меню «Прикрепить», загрузка в приватный бакет uploads/<uid>/…, превью над полем ввода и в сообщениях.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'main.dart';
import 'theme.dart';
import 'i18n.dart';

const kMaxAttachments = 5;
const _maxBytes = 20 * 1024 * 1024;
const _maxVideo = 14 * 1024 * 1024;

const _imgExt = {'jpg', 'jpeg', 'png', 'webp', 'gif'};
const _videoExt = {'mp4', 'mov', 'webm', '3gp', 'm4v'};
const _docExt = [
  'pdf', 'docx', 'txt', 'md', 'csv', 'json', 'html', 'htm', 'css', 'js', 'ts', 'py', 'dart', 'php', 'java', 'kt',
  'c', 'cpp', 'h', 'go', 'rs', 'sql', 'xml', 'yaml', 'yml', 'log',
];

String _mimeOf(String ext) => switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'mp4' || 'm4v' => 'video/mp4',
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      '3gp' => 'video/3gpp',
      'pdf' => 'application/pdf',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'md' => 'text/markdown',
      'csv' => 'text/csv',
      'html' || 'htm' => 'text/html',
      'css' => 'text/css',
      'json' => 'application/json',
      _ => 'text/plain', // код и прочий текст
    };

enum AttKind { image, video, doc }

AttKind kindOf(String ext) => _imgExt.contains(ext) ? AttKind.image : _videoExt.contains(ext) ? AttKind.video : AttKind.doc;

/// Локальные байты только что отправленных фото — чтобы показать сразу, без скачивания
final _localBytes = <String, Uint8List>{};
final _signed = <String, (String, DateTime)>{};

class PendingAtt {
  PendingAtt(this.name, this.ext, this.bytes);
  final String name, ext;
  final Uint8List bytes;
  String? path;
  bool failed = false;
  bool get ready => path != null;
  AttKind get kind => kindOf(ext);
}

String _rid() {
  final r = math.Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// Грузит файл в Storage; при успехе заполняет path
Future<void> uploadAtt(PendingAtt a) async {
  final uid = supa.auth.currentUser?.id;
  if (uid == null) throw Exception('no user');
  final path = '$uid/${_rid()}.${a.ext}';
  await supa.storage.from('uploads').uploadBinary(path, a.bytes,
      fileOptions: FileOptions(contentType: _mimeOf(a.ext), upsert: false));
  if (a.kind == AttKind.image) _localBytes[path] = a.bytes;
  a.path = path;
}

String _extOf(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

/// Красивое меню «Прикрепить». Возвращает выбранные файлы (или сообщение об ошибке через onError).
Future<List<PendingAtt>> pickAttachments(BuildContext context, {required int room, required void Function(String) onError}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _AttachSheet(room: room),
  );
  if (choice == null) return [];
  final out = <PendingAtt>[];
  var skipped = 0;
  void add(String name, Uint8List bytes) {
    final ext = _extOf(name) == 'jpeg' ? 'jpg' : _extOf(name);
    final kind = kindOf(ext);
    final ok = (_imgExt.contains(ext) || _videoExt.contains(ext) || _docExt.contains(ext)) &&
        bytes.length <= (kind == AttKind.video ? _maxVideo : _maxBytes);
    if (!ok || out.length >= room) {
      skipped++;
      return;
    }
    out.add(PendingAtt(name, ext, bytes));
  }

  try {
    final picker = ImagePicker();
    switch (choice) {
      case 'camera':
        final x = await picker.pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85);
        if (x != null) add(x.name.contains('.') ? x.name : '${x.name}.jpg', await x.readAsBytes());
      case 'photo':
        final xs = room > 1
            ? await picker.pickMultiImage(maxWidth: 2048, maxHeight: 2048, imageQuality: 85, limit: room)
            : [if (await picker.pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 85) case final x?) x];
        for (final x in xs) {
          add(x.name, await x.readAsBytes());
        }
      case 'video':
        final x = await picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(minutes: 3));
        if (x != null) add(x.name.contains('.') ? x.name : '${x.name}.mp4', await x.readAsBytes());
      case 'file':
        final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _docExt, allowMultiple: room > 1, withData: true);
        for (final f in r?.files ?? const <PlatformFile>[]) {
          if (f.bytes != null) add(f.name, f.bytes!);
        }
    }
  } catch (_) {
    onError(tr('Не смог открыть файлы. Проверь разрешения приложения.'));
    return out;
  }
  if (skipped > 0) {
    onError(choice == 'video'
        ? tr('Видео до 14 МБ, брат (это где-то минута). Обрежь и кидай.')
        : tr('Часть файлов не влезла: до {0} штук, до 20 МБ, только фото, PDF, Word, текст и код.', [kMaxAttachments]));
  }
  return out;
}

class _AttachSheet extends StatelessWidget {
  const _AttachSheet({required this.room});
  final int room;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final items = [
      if (!kIsWeb) ('camera', Icons.photo_camera_rounded, tr('Камера'), const [Color(0xFFFFB300), Color(0xFFFF5A36)]),
      ('photo', Icons.photo_library_rounded, tr('Фото'), const [Color(0xFFFF6FB5), Color(0xFF9B5CFF)]),
      ('video', Icons.videocam_rounded, tr('Видео'), const [Color(0xFFFF5A36), Color(0xFFE0245E)]),
      ('file', Icons.description_rounded, tr('Файл'), const [Color(0xFF3FA9FF), Color(0xFF2F6BFF)]),
    ];
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF151515) : Colors.white,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: dark ? Colors.white10 : Colors.black12),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 30, offset: Offset(0, 10))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(
            child: Container(width: 40, height: 4, decoration: BoxDecoration(color: k.muted.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(2))),
          ),
          const SizedBox(height: 16),
          Text(tr('Прикрепить'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(tr('Кореш глянет и разберётся: фото, видео, PDF, Word, код'), style: TextStyle(color: k.muted, fontSize: 13)),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final (id, icon, label, colors) in items)
                Expanded(
                  child: _Tile(icon: icon, label: label, colors: colors, onTap: () => Navigator.pop(context, id)),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: k.card, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Icon(Icons.lock_outline_rounded, size: 16, color: k.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  room < kMaxAttachments ? tr('Можно добавить ещё {0} · до 20 МБ, видео до 14 МБ', [room]) : tr('До {0} файлов · до 20 МБ, видео до 14 МБ · видишь только ты', [kMaxAttachments]),
                  style: TextStyle(color: k.muted, fontSize: 12),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.colors, required this.onTap});
  final IconData icon;
  final String label;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [BoxShadow(color: colors.last.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 6))],
            ),
            child: Icon(icon, color: Colors.white, size: 30),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        ]),
      ),
    );
  }
}

/// Полоска выбранных вложений над полем ввода
class PendingStrip extends StatelessWidget {
  const PendingStrip({super.key, required this.items, required this.onRemove});
  final List<PendingAtt> items;
  final void Function(PendingAtt) onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final a = items[i];
          return Stack(clipBehavior: Clip.none, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                width: a.kind == AttKind.image ? 72 : 150,
                height: 72,
                child: a.kind == AttKind.image
                    ? Image.memory(a.bytes, fit: BoxFit.cover)
                    : _FileChip(name: a.name, ext: a.ext, dense: true),
              ),
            ),
            if (!a.ready || a.failed)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(16)),
                  alignment: Alignment.center,
                  child: a.failed
                      ? const Icon(Icons.error_outline_rounded, color: Colors.redAccent)
                      : const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: kAccent)),
                ),
              ),
            Positioned(
              top: -6,
              right: -6,
              child: GestureDetector(
                onTap: () => onRemove(a),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: Colors.black, shape: BoxShape.circle, border: Border.all(color: Colors.white24)),
                  child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

List<Color> _colorsFor(String ext) => switch (kindOf(ext)) {
      AttKind.video => const [Color(0xFFFF5A36), Color(0xFFE0245E)],
      AttKind.image => const [Color(0xFFFF6FB5), Color(0xFF9B5CFF)],
      AttKind.doc => ext == 'pdf'
          ? const [Color(0xFFFF5A5A), Color(0xFFD62F2F)]
          : ext == 'docx'
              ? const [Color(0xFF3FA9FF), Color(0xFF2F6BFF)]
              : const [kAccent, kOrange],
    };

IconData _iconFor(String ext) => switch (kindOf(ext)) {
      AttKind.video => Icons.play_arrow_rounded,
      AttKind.image => Icons.image_rounded,
      AttKind.doc => ext == 'pdf'
          ? Icons.picture_as_pdf_rounded
          : ext == 'docx'
              ? Icons.description_rounded
              : Icons.code_rounded,
    };

class _FileChip extends StatelessWidget {
  const _FileChip({required this.name, required this.ext, this.dense = false});
  final String name, ext;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final k = KColors.of(context);
    return Container(
      color: dense ? k.card : null,
      padding: EdgeInsets.all(dense ? 10 : 0),
      child: Row(children: [
        Container(
          width: dense ? 36 : 40,
          height: dense ? 36 : 40,
          decoration: BoxDecoration(gradient: LinearGradient(colors: _colorsFor(ext)), borderRadius: BorderRadius.circular(11)),
          child: Icon(_iconFor(ext), color: Colors.white, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            Text(kindOf(ext) == AttKind.video ? tr('Видео') : ext.toUpperCase(), style: TextStyle(color: k.muted, fontSize: 11)),
          ]),
        ),
      ]),
    );
  }
}

// ---------- Вложения в отправленных сообщениях ----------

final _attLine = RegExp(r'^\[\[att:([0-9a-f-]{36}/[A-Za-z0-9_-]+\.([a-z0-9]{1,5}))\|([^\]\n]*)\]\]\s*$', multiLine: true);

/// Сообщение юзера -> (текст без служебных строк, вложения (путь, имя, расширение))
(String, List<(String, String, String)>) splitUserMessage(String content) {
  final atts = [for (final m in _attLine.allMatches(content)) (m.group(1)!, m.group(3)!, m.group(2)!)];
  return (content.replaceAll(_attLine, '').trim(), atts);
}

/// Служебная строка, такая же, как ставит сервер
String attMarker(PendingAtt a) => '[[att:${a.path}|${a.name.replaceAll(RegExp(r'[\[\]|\n\r]'), '')}]]';

class SentAttachments extends StatelessWidget {
  const SentAttachments({super.key, required this.items});
  final List<(String, String, String)> items;

  @override
  Widget build(BuildContext context) {
    final imgs = items.where((a) => kindOf(a.$3) == AttKind.image).toList();
    final files = items.where((a) => kindOf(a.$3) != AttKind.image).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (imgs.isNotEmpty)
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          runSpacing: 6,
          children: [for (final a in imgs) _SentImage(path: a.$1, size: imgs.length == 1 ? 220 : 120)],
        ),
      for (final a in files)
        Container(
          margin: const EdgeInsets.only(top: 6),
          width: 240,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: KColors.of(context).card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kAccent.withValues(alpha: 0.35)),
          ),
          child: _FileChip(name: a.$2, ext: a.$3),
        ),
    ]);
  }
}

class _SentImage extends StatefulWidget {
  const _SentImage({required this.path, required this.size});
  final String path;
  final double size;

  @override
  State<_SentImage> createState() => _SentImageState();
}

class _SentImageState extends State<_SentImage> {
  String? _url;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_localBytes.containsKey(widget.path)) return;
    final c = _signed[widget.path];
    if (c != null && c.$2.isAfter(DateTime.now())) {
      _url = c.$1;
      return;
    }
    supa.storage.from('uploads').createSignedUrl(widget.path, 3600).then((u) {
      _signed[widget.path] = (u, DateTime.now().add(const Duration(minutes: 50)));
      if (mounted) setState(() => _url = u);
    }).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  Widget _img(BoxFit fit) {
    final b = _localBytes[widget.path];
    if (b != null) return Image.memory(b, fit: fit);
    if (_url != null) return Image.network(_url!, fit: fit, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined));
    return Center(child: _failed ? const Icon(Icons.broken_image_outlined) : const CircularProgressIndicator(strokeWidth: 2));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        barrierColor: Colors.black87,
        builder: (ctx) => GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(maxScale: 5, child: Center(child: _img(BoxFit.contain))),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(width: widget.size, height: widget.size, color: KColors.of(context).card, child: _img(BoxFit.cover)),
      ),
    );
  }
}
