import 'dart:convert';
import 'dart:js_interop';

@JS('kimaroFolder')
external _Folder? get _folder;

extension type _Folder(JSObject _) implements JSObject {
  external JSBoolean supported();
  external JSPromise<JSString> pick();
  external JSPromise<JSString> state();
  external JSPromise<JSBoolean> grant();
  external JSPromise<JSAny?> forget();
  external JSPromise<JSString> search(JSString q);
}

bool folderSupported() => _folder?.supported().toDart ?? false;

Future<({String? name, bool ready})> folderState() async {
  final f = _folder;
  if (f == null || !folderSupported()) return (name: null, ready: false);
  try {
    final m = jsonDecode((await f.state().toDart).toDart) as Map;
    return (name: m['name'] as String?, ready: m['ready'] == true);
  } catch (_) {
    return (name: null, ready: false);
  }
}

/// null — пользователь закрыл окно выбора
Future<String?> pickFolder() async {
  try {
    return (await _folder!.pick().toDart).toDart;
  } catch (_) {
    return null;
  }
}

Future<bool> grantFolder() async {
  try {
    return (await _folder!.grant().toDart).toDart;
  } catch (_) {
    return false;
  }
}

Future<void> forgetFolder() async {
  try {
    await _folder?.forget().toDart;
  } catch (_) {}
}

Future<String> searchFolder(String q) async {
  try {
    return (await _folder!.search(q.toJS).toDart).toDart;
  } catch (e) {
    return 'Ошибка чтения папки.';
  }
}
