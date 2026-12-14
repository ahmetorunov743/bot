import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import 'files.dart';
import 'html_preview.dart';
import 'theme.dart';
import 'i18n.dart';

/// Открыть файл, который сделал Кореш, прямо в приложении: PDF — страницами,
/// HTML/SVG — живым превью (в песочнице) + код, остальное — текстом.
Future<void> openFilePreview(BuildContext context, FileSeg f, Future<void> Function(FileSeg) onDownload) {
  return Navigator.of(context).push(MaterialPageRoute(builder: (_) => FilePreviewScreen(file: f, onDownload: onDownload)));
}

class FilePreviewScreen extends StatelessWidget {
  const FilePreviewScreen({super.key, required this.file, required this.onDownload});
  final FileSeg file;
  final Future<void> Function(FileSeg) onDownload;

  bool get _isPdf => file.ext == 'pdf';
  bool get _isPage => file.ext == 'html' || file.ext == 'htm' || file.ext == 'svg';

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: file.content));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Скопировал 👌'))));
  }

  Widget _code(BuildContext context) {
    final k = KColors.of(context);
    return Container(
      color: k.card,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: SelectableText(file.content, style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.4)),
      ),
    );
  }

  /// Документ так же, как его сверстает PDF: заголовки, пункты, абзацы
  Widget _doc(BuildContext context) {
    final lines = file.content.split('\n');
    return Container(
      color: Colors.white,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
        itemCount: lines.length,
        itemBuilder: (_, i) {
          final l = lines[i].trimRight().replaceAll('**', '');
          const base = TextStyle(color: Colors.black87, fontSize: 15, height: 1.45);
          if (l.trim().isEmpty) return const SizedBox(height: 8);
          if (l.startsWith('# ')) {
            return Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 6),
                child: SelectableText(l.substring(2), style: base.copyWith(fontSize: 24, color: const Color(0xFF16223D))));
          }
          if (l.startsWith('## ')) {
            return Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: SelectableText(l.substring(3), style: base.copyWith(fontSize: 19, fontWeight: FontWeight.w600)));
          }
          if (l.startsWith('### ')) return SelectableText(l.substring(4), style: base.copyWith(fontWeight: FontWeight.w600));
          final b = RegExp(r'^\s*[-*•] ').firstMatch(l);
          if (b != null) return SelectableText('•  ${l.substring(b.end)}', style: base);
          return SelectableText(l, style: base);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final actions = [
      if (!_isPdf) IconButton(tooltip: tr('Скопировать'), icon: const Icon(Icons.copy_rounded), onPressed: () => _copy(context)),
      IconButton(tooltip: tr('Отправить'), icon: const Icon(Icons.ios_share_rounded), onPressed: () => shareGeneratedFile(file).catchError((_) {})),
      IconButton(tooltip: tr('Скачать'), icon: const Icon(Icons.download_rounded), onPressed: () => onDownload(file)),
    ];
    final title = Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16));

    if (_isPdf && kIsWeb) {
      // На сайте не тянем pdf.js с чужого CDN (старая версия с уязвимостью) — показываем документ текстом
      return Scaffold(appBar: AppBar(title: title, actions: actions), body: _doc(context));
    }
    if (_isPdf) {
      return Scaffold(
        appBar: AppBar(title: title, actions: actions),
        body: PdfPreview(
          build: (_) => buildPdf(file.content),
          pdfFileName: file.name,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          allowPrinting: true,
          allowSharing: true,
        ),
      );
    }
    if (_isPage) {
      return DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: title,
            actions: actions,
            bottom: TabBar(tabs: [Tab(text: tr('Превью')), Tab(text: tr('Код'))]),
          ),
          body: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [
            HtmlPreview(html: file.content),
            _code(context),
          ]),
        ),
      );
    }
    return Scaffold(appBar: AppBar(title: title, actions: actions), body: _code(context));
  }
}
