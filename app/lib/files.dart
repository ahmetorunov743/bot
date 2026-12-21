import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

/// Кусок ответа: обычный текст, блок кода (копируется отдельно) или файл.
sealed class Segment {}

class TextSeg extends Segment {
  TextSeg(this.text);
  final String text;
}

class CodeSeg extends Segment {
  CodeSeg(this.lang, this.code);
  final String lang;
  final String code;
}

/// Картинка, которую нарисовал Кореш: путь в приватном бакете images
class ImageSeg extends Segment {
  ImageSeg(this.path);
  final String path;
}

/// Готовый офисный документ (Word/Excel/PowerPoint/PDF): путь в приватном бакете outputs
class DocSeg extends Segment {
  DocSeg(this.path, this.name);
  final String path;
  final String name;
  String get ext => path.split('.').last;
}

/// Действие плагина (GitHub/почта), которое ждёт «да» пользователя
class ConfirmSeg extends Segment {
  ConfirmSeg(this.id);
  final String id;
}

class FileSeg extends Segment {
  FileSeg(this.name, this.content);
  final String name;
  final String content;
  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : 'txt';
}

/// Расширения, которые разрешаем скачать. Исполняемое (exe, bat, apk, ps1…) — никогда.
const allowedExt = {
  'html', 'htm', 'css', 'js', 'ts', 'jsx', 'tsx', 'php', 'py', 'json', 'xml', 'csv', 'txt', 'md', 'sql',
  'java', 'kt', 'dart', 'c', 'cpp', 'h', 'cs', 'go', 'rs', 'rb', 'swift', 'yaml', 'yml', 'svg', 'pdf', 'ini', 'env.example',
};

final _fence = RegExp(r'```([^\n`]*)\n([\s\S]*?)(?:```|$)');

/// Режем ответ модели на куски. ```file:имя.ext — файл, ```lang — код для копирования.
List<Segment> parseSegments(String s) {
  final out = <Segment>[];
  var pos = 0;
  for (final m in _fence.allMatches(s)) {
    if (m.start > pos) _addText(out, s.substring(pos, m.start));
    final info = m.group(1)!.trim();
    final body = m.group(2)!.replaceAll(RegExp(r'\n$'), '');
    final fm = RegExp(r'^file[:\s]+(.+)$', caseSensitive: false).firstMatch(info);
    final name = fm == null ? null : safeFileName(fm.group(1)!);
    if (name != null) {
      out.add(FileSeg(name, body));
    } else {
      out.add(CodeSeg(info, body));
    }
    pos = m.end;
  }
  if (pos < s.length) _addText(out, s.substring(pos));
  return out;
}

final _imgLine = RegExp(r'^\[\[img:([\w\-]+/[\w\-]+\.(?:png|jpe?g|webp))\]\]$');
final _confirmLine = RegExp(r'^\[\[confirm:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\]\]$');
final _docLine = RegExp(r'^\[\[doc:([\w\-]+/[\w\-]+\.(?:docx|xlsx|pptx|pdf))\|([^\]\|\n/\\]{1,90})\]\]$');

void _addText(List<Segment> out, String t) {
  final buf = <String>[];
  void flush() {
    final x = buf.join('\n').trim();
    if (x.isNotEmpty) out.add(TextSeg(x));
    buf.clear();
  }

  for (final line in t.split('\n')) {
    final m = _imgLine.firstMatch(line.trim());
    final d = _docLine.firstMatch(line.trim());
    final c = _confirmLine.firstMatch(line.trim());
    if (c != null) {
      flush();
      out.add(ConfirmSeg(c.group(1)!));
    } else if (m != null) {
      flush();
      out.add(ImageSeg(m.group(1)!));
    } else if (d != null) {
      flush();
      out.add(DocSeg(d.group(1)!, d.group(2)!));
    } else {
      buf.add(line);
    }
  }
  flush();
}

/// Только имя файла: без путей, без странных символов, разрешённое расширение
String? safeFileName(String raw) {
  var n = raw.trim().split(RegExp(r'[\\/]')).last;
  n = n.replaceAll(RegExp(r'[^\w.\-а-яА-ЯёЁ ]'), '_').replaceAll(RegExp(r'\s+'), '_');
  n = n.replaceAll(RegExp(r'^\.+'), '');
  if (n.isEmpty || n.length > 80) return null;
  final ext = n.contains('.') ? n.split('.').last.toLowerCase() : '';
  if (!allowedExt.contains(ext)) return null;
  return n;
}

/// Кусок текста: обычный или ссылка (только http/https — никаких javascript: и прочего)
class TextPiece {
  const TextPiece(this.text, [this.url]);
  final String text;
  final String? url;
}

final _linkRe = RegExp(r'''\[([^\]\n]{1,200})\]\((https?://[^\s)]+)\)|https?://[^\s<>"'\]\[]+''');

List<TextPiece> splitLinks(String s) {
  final out = <TextPiece>[];
  var pos = 0;
  for (final m in _linkRe.allMatches(s)) {
    var url = m.group(2) ?? m.group(0)!;
    var label = m.group(1);
    var end = m.end;
    if (label == null) {
      // хвостовая пунктуация — не часть ссылки
      final trimmed = url.replaceFirst(RegExp(r'[.,;:!?)»]+$'), '');
      end -= url.length - trimmed.length;
      url = trimmed;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) continue;
    if (m.start > pos) out.add(TextPiece(s.substring(pos, m.start)));
    // Подпись ссылки может врать («сбербанк» → левый сайт): рядом всегда показываем настоящий домен
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    out.add(TextPiece(label == null || label.trim() == url ? url : '${label.trim()} ($host)', url));
    pos = end;
  }
  if (pos < s.length) out.add(TextPiece(s.substring(pos)));
  return out;
}

/// Ответ без служебных строк [[img:…]] — для копирования
String stripImageMarkers(String s) => s.replaceAll(RegExp(r'^\[\[(img|doc|confirm):[^\]\n]*\]\]\s*$', multiLine: true), '').trim();

/// MIME для офисных документов
String docMime(String ext) => switch (ext) {
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      _ => 'application/pdf',
    };

/// Текст для озвучки: без кода и файлов, без markdown-мусора и эмодзи
String speakableText(String s) {
  final b = StringBuffer();
  for (final seg in parseSegments(s)) {
    if (seg is TextSeg) b.writeln(seg.text);
  }
  return b
      .toString()
      .replaceAll(RegExp(r'`[^`]*`'), '')
      .replaceAll(RegExp(r'[*_#>~|]'), '')
      .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
      .replaceAll(RegExp(r'https?://\S+'), '') // ссылки вслух не читаем
      .replaceAll(RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]', unicode: true), '')
      .trim();
}

/// Сохраняет файл: в браузере — скачивание, на телефоне — в «Загрузки» приложения.
/// Скачать файл. На сайте — обычная загрузка браузера; в APK — системное окно «Сохранить как»
/// (юзер сам выбирает папку, например «Загрузки»). null — юзер передумал.
Future<String?> saveGeneratedFile(FileSeg f) async {
  final base = f.name.substring(0, f.name.length - f.ext.length - 1);
  final isPdf = f.ext == 'pdf';
  final bytes = isPdf ? await buildPdf(f.content) : Uint8List.fromList(utf8.encode(f.content));
  return saveBytes(base, f.ext, bytes, pdf: isPdf);
}

/// Поделиться готовым файлом: системное меню «Отправить» (Telegram, WhatsApp, почта…).
/// Где браузер не умеет делиться файлами — просто скачиваем.
Future<void> shareGeneratedFile(FileSeg f) async {
  final isPdf = f.ext == 'pdf';
  final bytes = isPdf ? await buildPdf(f.content) : Uint8List.fromList(utf8.encode(f.content));
  await shareBytes(f.name, bytes, isPdf ? 'application/pdf' : 'text/plain');
}

Future<void> shareBytes(String name, Uint8List bytes, String mime) async {
  final dot = name.lastIndexOf('.');
  try {
    final r = await SharePlus.instance.share(ShareParams(files: [XFile.fromData(bytes, name: name, mimeType: mime)], fileNameOverrides: [name]));
    if (r.status != ShareResultStatus.unavailable) return;
  } catch (_) {
    if (!kIsWeb) rethrow;
  }
  // Браузер на компе не умеет «поделиться» — отдаём как скачивание
  await saveBytes(dot > 0 ? name.substring(0, dot) : name, dot > 0 ? name.substring(dot + 1) : 'bin', bytes,
      pdf: mime == 'application/pdf');
}

Future<String?> saveBytes(String base, String ext, Uint8List bytes, {bool pdf = false, MimeType? mime}) {
  final type = mime ?? (pdf ? MimeType.pdf : MimeType.custom);
  // octet-stream: браузер скачивает, а не открывает (никакого исполнения HTML/JS на нашем домене)
  final custom = type == MimeType.custom ? 'application/octet-stream' : null;
  if (kIsWeb) {
    return FileSaver.instance.saveFile(name: base, bytes: bytes, fileExtension: ext, mimeType: type, customMimeType: custom);
  }
  return FileSaver.instance.saveAs(name: base, bytes: bytes, fileExtension: ext, mimeType: type, customMimeType: custom);
}

/// PDF из простого текста/markdown: # заголовки, - списки, обычные абзацы. Кириллица через Roboto.
Future<Uint8List> buildPdf(String text) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final doc = pw.Document();
  final blocks = <pw.Widget>[];
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      blocks.add(pw.SizedBox(height: 6));
    } else if (line.startsWith('# ')) {
      blocks.add(pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8, bottom: 6),
          child: pw.Text(line.substring(2), style: pw.TextStyle(fontSize: 22, color: PdfColor.fromHex('#16223D')))));
    } else if (line.startsWith('## ')) {
      blocks.add(pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 4), child: pw.Text(line.substring(3), style: const pw.TextStyle(fontSize: 17))));
    } else if (line.startsWith('### ')) {
      blocks.add(pw.Text(line.substring(4), style: const pw.TextStyle(fontSize: 14)));
    } else if (RegExp(r'^\s*[-*•] ').hasMatch(line)) {
      blocks.add(pw.Bullet(text: line.replaceFirst(RegExp(r'^\s*[-*•] '), '').replaceAll('**', ''), style: const pw.TextStyle(fontSize: 11.5)));
    } else {
      blocks.add(pw.Text(line.replaceAll('**', ''), style: const pw.TextStyle(fontSize: 11.5, lineSpacing: 2)));
    }
  }
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(40),
    theme: pw.ThemeData.withFont(base: font, bold: font),
    build: (_) => blocks,
  ));
  return doc.save();
}
