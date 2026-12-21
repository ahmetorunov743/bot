bool folderSupported() => false;
Future<({String? name, bool ready})> folderState() async => (name: null, ready: false);
Future<String?> pickFolder() async => null;
Future<bool> grantFolder() async => false;
Future<void> forgetFolder() async {}
Future<String> searchFolder(String q) async => 'unsupported';
