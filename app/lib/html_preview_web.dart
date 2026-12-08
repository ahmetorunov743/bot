import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

int _seq = 0;

class HtmlPreview extends StatefulWidget {
  const HtmlPreview({super.key, required this.html});
  final String html;

  @override
  State<HtmlPreview> createState() => _HtmlPreviewState();
}

class _HtmlPreviewState extends State<HtmlPreview> {
  late final String _type = 'koresh-html-${_seq++}';

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_type, (int _) {
      final f = web.HTMLIFrameElement()
        // ВАЖНО: без allow-same-origin — скрипты страницы не видят наш домен, куки и токены
        ..setAttribute('sandbox', 'allow-scripts')
        ..setAttribute('referrerpolicy', 'no-referrer')
        ..srcdoc = widget.html.toJS
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.background = 'white';
      return f;
    });
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _type);
}
