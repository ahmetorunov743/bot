// Превью HTML/SVG, которые сделал Кореш. Код страницы изолирован от приложения:
// на сайте — iframe с sandbox без allow-same-origin (нет доступа к нашему домену и сессии),
// в APK — отдельный WebView без доступа к данным приложения.
export 'html_preview_io.dart' if (dart.library.js_interop) 'html_preview_web.dart';
