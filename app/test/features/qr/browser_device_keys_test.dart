@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:campus/src/features/qr/data/browser_device_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:web/web.dart';

import '../../core/api/private_document_browser_cases.dart';
import 'fixtures.dart';

void main() {
  // Keep app browser boundary cases together in the existing Chrome CI entry.
  group(
    'private chat document browser transport',
    registerPrivateDocumentBrowserCases,
  );

  test(
    'persists a non-extractable key and reuses it across managers',
    () async {
      final scope = const Uuid().v7();
      final registrar = FakeDeviceKeyRegistrar((_) async => qrKeyId);
      final first = browserDeviceKeys(registrar, () async => scope)!;
      final second = browserDeviceKeys(registrar, () async => scope)!;

      expect(await Future.wait([first.available(), second.available()]), [
        true,
        true,
      ]);
      final keys = await Future.wait([first.ensure(), second.ensure()]);
      expect(keys.first.publicKey, keys.last.publicKey);
      expect(
        registrar.calls.map((call) => call.idempotencyKey).toSet(),
        hasLength(1),
      );

      final opened = window.indexedDB.open('campus-qr-keys');
      final db = await _result(opened) as IDBDatabase;
      try {
        final request = db
            .transaction('device-keys'.toJS)
            .objectStore('device-keys')
            .get(scope.toJS);
        final saved = (await _result(request)) as JSObject;
        final privateKey = saved.getProperty<CryptoKey>('privateKey'.toJS);
        expect(privateKey.extractable, isFalse);
        await expectLater(
          window.crypto.subtle.exportKey('pkcs8', privateKey).toDart,
          throwsA(anything),
        );
      } finally {
        db.close();
      }
    },
  );

  test(
    'missing Ed25519 support leaves only the numeric method available',
    () async {
      final subtle = window.crypto.subtle;
      final generate = subtle.getProperty<JSFunction>('generateKey'.toJS);
      subtle.setProperty(
        'generateKey'.toJS,
        ((
          JSAny? algorithm,
          JSAny? extractable,
          JSAny? usages,
        ) => Future<JSAny?>.error(UnsupportedError('Ed25519')).toJS).toJS,
      );
      addTearDown(() => subtle.setProperty('generateKey'.toJS, generate));
      final registrar = FakeDeviceKeyRegistrar((_) async => qrKeyId);
      final manager = browserDeviceKeys(
        registrar,
        () async => const Uuid().v7(),
      )!;
      expect(await manager.available(), isFalse);
      expect(registrar.calls, isEmpty);
    },
  );
}

Future<JSAny?> _result(IDBRequest request) {
  final done = Completer<JSAny?>();
  request.onsuccess = ((Event _) => done.complete(request.result)).toJS;
  request.onerror = ((Event _) => done.completeError(
    StateError('IndexedDB error'),
  )).toJS;
  return done.future;
}
