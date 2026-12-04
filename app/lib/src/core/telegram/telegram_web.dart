import 'dart:js_interop';

import 'package:flutter/foundation.dart';

import 'telegram_mini_app.dart';

@JS('Telegram')
external _Telegram? get _telegram;

extension type _Telegram._(JSObject _) implements JSObject {
  @JS('WebApp')
  external _WebApp? get webApp;
}

extension type _WebApp._(JSObject _) implements JSObject {
  external String get initData;
  external _InitData get initDataUnsafe;
  external String get platform;
  external String get colorScheme;
  @JS('BackButton')
  external _BackButton? get backButton;

  external bool isVersionAtLeast(String version);
  external void ready();
  external void onEvent(String event, JSFunction callback);
  external void offEvent(String event, JSFunction callback);
  external void showScanQrPopup(JSObject params, JSFunction callback);
  external void closeScanQrPopup();
}

extension type _InitData._(JSObject _) implements JSObject {
  @JS('start_param')
  external String? get startParameter;
}

extension type _BackButton._(JSObject _) implements JSObject {
  external void show();
  external void hide();
  external void onClick(JSFunction callback);
  external void offClick(JSFunction callback);
}

extension type _ScanParams._(JSObject _) implements JSObject {
  external _ScanParams({String text});
}

TelegramMiniApp? detectTelegramMiniApp() {
  final app = _telegram?.webApp;
  return app == null ? null : _TelegramWebApp(app);
}

class _TelegramWebApp extends TelegramMiniApp {
  _TelegramWebApp(this._app) {
    _app.onEvent('themeChanged', _themeChanged);
  }

  final _WebApp _app;
  late final JSFunction _themeChanged = notifyListeners.toJS;
  JSFunction? _back;
  bool _scannerOpen = false;

  @override
  String get initData => _app.initData;

  @override
  String? get startParameter => _app.initDataUnsafe.startParameter;

  @override
  bool get isDark => _app.colorScheme == 'dark';

  @override
  bool get canScanQr =>
      const {'android', 'android_x', 'ios'}.contains(_app.platform) &&
      _app.isVersionAtLeast('6.4');

  @override
  void ready() => _app.ready();

  @override
  void setBackButton(VoidCallback? onBack) {
    final button = _app.backButton;
    if (button == null || !_app.isVersionAtLeast('6.1')) return;
    if (_back case final previous?) button.offClick(previous);
    final callback = onBack?.toJS;
    _back = callback;
    if (callback == null) {
      button.hide();
    } else {
      button.onClick(callback);
      button.show();
    }
  }

  @override
  bool showQrScanner(String title, ValueChanged<String> onCode) {
    if (!canScanQr) return false;
    try {
      _app.showScanQrPopup(
        _ScanParams(text: title),
        ((JSString text) {
          _scannerOpen = false;
          onCode(text.toDart);
          return true.toJS;
        }).toJS,
      );
      _scannerOpen = true;
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void closeQrScanner() {
    if (!_scannerOpen) return;
    _scannerOpen = false;
    _app.closeScanQrPopup();
  }

  @override
  void dispose() {
    closeQrScanner();
    setBackButton(null);
    _app.offEvent('themeChanged', _themeChanged);
    super.dispose();
  }
}
