import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('campusPush')
external JSObject? get _bridge;

@JS('campusPush.permission')
external JSString _permission();
@JS('campusPush.prepare')
external JSPromise<JSString?> _prepare(JSString key);
@JS('campusPush.enable')
external JSPromise<JSString?> _enable(JSString key);
@JS('campusPush.disable')
external JSPromise<JSAny?> _disable();
@JS('campusPush.takeOpen')
external JSString? _takeOpen();

bool get supportsWebPush => _bridge != null;

String browserPushPermission() => _permission().toDart;

Future<String?> prepareBrowserPush(String key) async =>
    (await _prepare(key.toJS).toDart)?.toDart;

Future<String?> enableBrowserPush(String key) async =>
    (await _enable(key.toJS).toDart)?.toDart;

Future<void> disableBrowserPush() async {
  await _disable().toDart;
}

void listenForBrowserPushClicks(void Function() listener) {
  web.window.addEventListener(
    'campus-push-open',
    ((web.Event _) {
      listener();
    }).toJS,
  );
}

String? takeBrowserPushClick() => _takeOpen()?.toDart;
