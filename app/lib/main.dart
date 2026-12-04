import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show BrowserContextMenu;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'src/app.dart';
import 'src/core/api/client_info.dart';
import 'src/core/auth/auth_service.dart';
import 'src/core/auth/auth_session.dart';
import 'src/features/chat/application/chat_queue.dart';
import 'src/features/notifications/application/android_push_runtime.dart';
import 'src/features/notifications/application/desktop_notification_runtime.dart';
import 'src/features/notifications/application/web_push_runtime.dart';
import 'src/features/notifications/data/desktop_notifications.dart';
import 'src/features/notifications/data/web_push_platform.dart';
import 'src/features/qr/application/offline_qr_queue.dart';
import 'src/features/settings/application/settings_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) await BrowserContextMenu.disableContextMenu();
  final package = await PackageInfo.fromPlatform();
  AndroidPushRuntime? push;
  WebPushRuntime? webPush;
  DesktopNotificationRuntime? desktop;
  final container = ProviderContainer(
    overrides: [
      clientInfoProvider.overrideWithValue(ClientInfo.current(package)),
      webPushRuntimeProvider.overrideWith((ref) => webPush),
      beforeSignOutProvider.overrideWithValue(() async {
        await push?.signingOut();
        await webPush?.signingOut();
        await desktop?.signingOut();
      }),
    ],
  );
  // Load language and theme before the first frame to avoid a flash of
  // default settings; a failure falls back to defaults inside the app.
  await container
      .read(settingsControllerProvider.future)
      .then<void>((_) {}, onError: (Object _) {});
  // Restore the session before the first frame, so the app opens on the
  // right screen: home when signed in, otherwise sign-in.
  await container.read(authStatusProvider.future);
  // The durable chat queue is part of the app session: a process restart
  // resumes saved messages and reconnects without opening a chat screen.
  startChatQueueRuntime(container);
  if (supportsOfflineQr) startOfflineQrQueueRuntime(container);
  if (supportsWebPush) webPush = WebPushRuntime(container)..start();
  if (supportsDesktopNotifications) {
    final runtime = desktop = DesktopNotificationRuntime(container);
    unawaited(runtime.start());
  }
  runApp(
    UncontrolledProviderScope(container: container, child: const CampusApp()),
  );
  if (supportsAndroidPush) {
    push = AndroidPushRuntime(container)..start();
  }
}
