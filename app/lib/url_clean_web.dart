import 'package:web/web.dart' as web;

/// Убираем ?code=&state= из адресной строки, чтобы код не остался в истории браузера
void cleanBrowserUrl() {
  final loc = web.window.location;
  web.window.history.replaceState(null, '', '${loc.origin}${loc.pathname}');
}
