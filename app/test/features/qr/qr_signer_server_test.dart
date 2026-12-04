import 'dart:convert';

import 'package:campus/src/core/api/generated/device_keys/device_keys_client.dart';
import 'package:campus/src/features/qr/data/browser_device_keys_stub.dart'
    if (dart.library.js_interop) 'package:campus/src/features/qr/data/browser_device_keys.dart';
import 'package:campus/src/features/qr/data/device_key_manager.dart';
import 'package:campus/src/features/qr/data/device_key_registrar.dart';
import 'package:campus/src/features/qr/data/device_key_store.dart';
import 'package:campus/src/features/qr/domain/qr_document.dart';
import 'package:campus/src/features/qr/domain/qr_signing.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

const _server = String.fromEnvironment('QR_TEST_SERVER');
const _claims = String.fromEnvironment('QR_TEST_CLAIMS');

void main() {
  test('the server accepts a code produced by the platform signer', () async {
    final claims = jsonDecode(_claims) as Map<String, Object?>;
    final dio = Dio(BaseOptions(baseUrl: Uri.parse(_server).origin));
    addTearDown(dio.close);
    final registrar = CampusDeviceKeyRegistrar(DeviceKeysClient(dio));
    FlutterSecureStorage.setMockInitialValues({});
    final scope = const Uuid().v7();
    Future<String> loadScope() async => scope;
    DeviceKeys newManager() =>
        browserDeviceKeys(registrar, loadScope) ??
        DeviceKeyManager(
          SecureDeviceKeyStore(const FlutterSecureStorage(), loadScope),
          registrar,
        );
    final key = await newManager().ensure();
    final reloaded = await newManager().ensure();
    expect(reloaded.publicKey, key.publicKey);
    expect(reloaded.keyId, key.keyId);

    final listingId = claims['listing_id']! as String;
    final interactionId = claims['interaction_id']! as String;
    final time = await dio.get<Map<String, Object?>>('/api/v1/time');
    final document = await signOnlineQr(
      key: reloaded,
      listingId: listingId,
      interactionId: interactionId,
      presenterId: claims['presenter_id']! as String,
      issuedAt: DateTime.parse(time.data!['now']! as String),
      nonce: const Uuid().v7(),
    );
    final scanned = readScannedQr(
      document.encode(),
      listingId: listingId,
      interactionId: interactionId,
      viewerId: claims['scanner_id']! as String,
    );
    expect(scanned, isA<UsableQr>());
    final response = await dio.post<Map<String, Object?>>(
      '/api/v1/listings/$listingId/interactions/$interactionId/qr',
      data: jsonDecode((scanned as UsableQr).document.encode()),
    );
    expect(response.data!['status'], 'completed');
    expect(response.data!['completion_method'], 'qr');
  }, skip: _server.isEmpty);
}
