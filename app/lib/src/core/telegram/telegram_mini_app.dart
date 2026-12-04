import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'telegram_stub.dart' if (dart.library.js_interop) 'telegram_web.dart';

/// The Telegram client hosting the web app. Launch data is opaque to Dart.
abstract class TelegramMiniApp extends ChangeNotifier {
  String get initData;
  String? get startParameter => null;
  bool get isDark;
  bool get canScanQr;

  void ready();
  void setBackButton(VoidCallback? onBack);
  bool showQrScanner(String title, ValueChanged<String> onCode);
  void closeQrScanner();
}

final telegramMiniAppProvider = Provider<TelegramMiniApp?>((ref) {
  final app = detectTelegramMiniApp();
  ref.onDispose(() => app?.dispose());
  return app;
});

/// A fresh, valid launch whose Telegram identity still needs an account link.
final telegramLinkOfferProvider = NotifierProvider<TelegramLinkOffer, bool>(
  TelegramLinkOffer.new,
);

class TelegramLinkOffer extends Notifier<bool> {
  @override
  bool build() => false;

  void show() => state = true;
  void dismiss() => state = false;
}
