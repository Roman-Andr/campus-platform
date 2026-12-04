import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/l10n/l10n.dart';

bool get supportsDesktopNotifications =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };

class DesktopNotifications with WindowListener, TrayListener {
  LocalNotification? _shown;
  bool _trayReady = false;
  bool _windowReady = false;

  Future<void> start(AppLocalizations strings) async {
    try {
      await localNotifier.setup(appName: 'Campus');
    } on Object {
      // The OS may disable native notifications.
    }
    try {
      await windowManager.ensureInitialized();
      _windowReady = true;
      await trayManager.setIcon(
        defaultTargetPlatform == TargetPlatform.windows
            ? 'windows/runner/resources/app_icon.ico'
            : 'assets/icon/icon.png',
      );
      await setTrayLanguage(strings);
      trayManager.addListener(this);
      windowManager.addListener(this);
      _trayReady = true;
    } on Object {
      // The system taskbar still provides normal window controls.
    }
  }

  Future<void> setTrayLanguage(AppLocalizations strings) async {
    try {
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'open', label: strings.notificationTrayOpen),
            MenuItem(key: 'exit', label: strings.notificationTrayExit),
          ],
        ),
      );
    } on Object {
      // Window controls still work if the tray provider has disappeared.
    }
  }

  Future<void> show({
    required String id,
    required String body,
    required AppLocalizations strings,
    required VoidCallback open,
  }) async {
    await clear();
    final toast = LocalNotification(
      identifier: id,
      title: strings.appTitle,
      body: body,
      actions: [LocalNotificationAction(text: strings.notificationTrayOpen)],
    );
    void activate() {
      unawaited(_showWindow());
      open();
    }

    toast
      ..onClick = activate
      ..onClickAction = (_) => activate();
    _shown = toast;
    try {
      await toast.show();
    } on Object {
      await clear();
    }
  }

  Future<void> clear() async {
    final toast = _shown;
    _shown = null;
    if (toast == null) return;
    toast
      ..onClick = null
      ..onClickAction = null;
    try {
      await toast.destroy();
    } on Object {
      localNotifier.removeListener(toast);
    }
  }

  @override
  void onWindowMinimize() => unawaited(_minimize());

  Future<void> _minimize() async {
    if (!_trayReady) return;
    try {
      if (defaultTargetPlatform == TargetPlatform.linux) {
        // A GNOME desktop without an indicator host needs its taskbar entry.
        final bus = DBusClient.session();
        try {
          if (!await bus.nameHasOwner('org.kde.StatusNotifierWatcher')) return;
        } finally {
          await bus.close();
        }
      }
      if (await windowManager.isMinimized()) await windowManager.hide();
    } on Object {
      // Keep the ordinary minimized window when the tray is unavailable.
    }
  }

  Future<void> _showWindow() async {
    if (!_windowReady) return;
    try {
      await windowManager.show();
      await windowManager.focus();
    } on Object {
      // The user can still reach the app through the system window controls.
    }
  }

  @override
  void onTrayIconMouseDown() => unawaited(_showWindow());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        unawaited(_showWindow());
      case 'exit':
        unawaited(windowManager.destroy());
    }
  }
}
