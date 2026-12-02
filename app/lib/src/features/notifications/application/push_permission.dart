import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/android_push.dart';
import 'android_push_runtime.dart' show supportsAndroidPush;

/// A read-only view of the Android permission and channel, when available.
final pushPermissionProvider = FutureProvider.autoDispose<bool?>((ref) async {
  if (!supportsAndroidPush) return null;
  const platform = AndroidPush();
  try {
    return await platform.available()
        ? await platform.notificationsEnabled()
        : null;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
});
