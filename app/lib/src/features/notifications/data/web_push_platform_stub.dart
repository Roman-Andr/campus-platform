bool get supportsWebPush => false;

String browserPushPermission() => 'denied';
Future<String?> prepareBrowserPush(String key) async => null;
Future<String?> enableBrowserPush(String key) async => null;
Future<void> disableBrowserPush() async {}

void listenForBrowserPushClicks(void Function() listener) {}
String? takeBrowserPushClick() => null;
