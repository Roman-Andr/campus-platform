import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../data/browser_device_keys_stub.dart'
    if (dart.library.js_interop) '../data/browser_device_keys.dart';
import '../data/device_key_manager.dart';
import '../data/device_key_registrar.dart';
import '../data/device_key_store.dart';

/// Storage of the Ed25519 device key, namespaced by the local session.
final deviceKeyStoreProvider = Provider<DeviceKeyStore>((ref) {
  ref.watch(authStatusProvider.select((status) => status.asData?.value));
  final auth = ref.watch(authStorageProvider);
  String? owner;
  return SecureDeviceKeyStore(
    ref.watch(secureStorageProvider),
    () async => owner ??= await auth.cacheNamespace(),
  );
});

/// The device signing key registered with the server.
final deviceKeyManagerProvider = Provider<DeviceKeys>((ref) {
  final registrar = CampusDeviceKeyRegistrar(
    ref.watch(campusApiProvider).deviceKeys,
  );
  if (kIsWeb) {
    ref.watch(authStatusProvider.select((status) => status.asData?.value));
    final auth = ref.watch(authStorageProvider);
    String? owner;
    return browserDeviceKeys(
      registrar,
      () async => owner ??= await auth.cacheNamespace(),
    )!;
  }
  return DeviceKeyManager(ref.watch(deviceKeyStoreProvider), registrar);
});

/// Whether this client can present a securely signed online meeting QR code.
final meetingQrPresentationProvider = FutureProvider<bool>((ref) async {
  if (!kIsWeb) return true;
  final keys = ref.watch(deviceKeyManagerProvider) as BrowserDeviceKeys;
  return keys.available();
});

bool canPresentMeetingQr(WidgetRef ref) =>
    !kIsWeb || (ref.watch(meetingQrPresentationProvider).value ?? false);
