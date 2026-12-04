import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';
import 'package:web/web.dart';

import '../domain/base64url.dart';
import '../domain/qr_signing.dart';
import 'device_key_manager.dart';

BrowserDeviceKeys? browserDeviceKeys(
  DeviceKeyRegistrar registrar,
  Future<String> Function() scope,
) => _WebDeviceKeys(registrar, scope);

const _algorithm = 'Ed25519';
const _database = 'campus-qr-keys';
const _store = 'device-keys';

extension type _KeyPair(JSObject _) implements JSObject {
  external CryptoKey get privateKey;
  external CryptoKey get publicKey;
}

extension type _StoredKey._(JSObject _) implements JSObject {
  external factory _StoredKey({
    CryptoKey privateKey,
    String publicKey,
    String registration,
  });

  external CryptoKey get privateKey;
  external String get publicKey;
  external String get registration;
}

class _WebDeviceKeys implements BrowserDeviceKeys {
  _WebDeviceKeys(this._registrar, this._scope);

  final DeviceKeyRegistrar _registrar;
  final Future<String> Function() _scope;
  Future<_StoredKey>? _loading;
  Future<QrSigningKey>? _registration;

  @override
  Future<bool> available() async {
    try {
      final key = await _load();
      await _sign(key.privateKey, const []);
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<QrSigningKey?> registeredKey() async => null;

  @override
  Future<QrSigningKey> ensure() =>
      _registration ??= _register().whenComplete(() => _registration = null);

  Future<QrSigningKey> _register() async {
    var key = await _load();
    for (var attempt = 0; ; attempt++) {
      try {
        final id = await _registrar.register(
          publicKey: key.publicKey,
          idempotencyKey: key.registration,
        );
        final privateKey = key.privateKey;
        return QrSigningKey.withSigner(
          keyId: id,
          publicKey: key.publicKey,
          sign: (bytes) => _sign(privateKey, bytes),
        );
      } on Object catch (error) {
        if (attempt > 0 || !isDeviceKeyConflict(error)) rethrow;
        key = await _load(replacing: key.registration);
      }
    }
  }

  Future<List<int>> _sign(CryptoKey key, List<int> bytes) async {
    final signature = await window.crypto.subtle
        .sign(_algorithm.toJS, key, Uint8List.fromList(bytes).toJS)
        .toDart;
    return (signature as JSArrayBuffer).toDart.asUint8List();
  }

  Future<_StoredKey> _load({String? replacing}) => replacing == null
      ? (_loading ??= _readOrCreate().whenComplete(() => _loading = null))
      : _readOrCreate(replacing: replacing);

  Future<_StoredKey> _readOrCreate({String? replacing}) async {
    try {
      final scope = (await _scope()).toJS;
      final request = window.indexedDB.open(_database, 1);
      request.onupgradeneeded = ((Event _) {
        (request.result as IDBDatabase).createObjectStore(_store);
      }).toJS;
      final db = await _result(request) as IDBDatabase;
      try {
        final read = db.transaction(_store.toJS).objectStore(_store).get(scope);
        final saved = (await _result(read)) as _StoredKey?;
        if (saved != null && saved.registration != replacing) {
          return _nonExtractable(saved);
        }
        final created = await _generate();
        return await _save(db, scope, created, replacing);
      } finally {
        db.close();
      }
    } on Object {
      throw UnsupportedError('Protected browser QR storage is unavailable');
    }
  }

  _StoredKey _nonExtractable(_StoredKey key) {
    if (key.privateKey.extractable) {
      throw StateError('Expected a non-extractable browser key');
    }
    return key;
  }

  Future<_StoredKey> _generate() async {
    final subtle = window.crypto.subtle;
    final pair =
        (await subtle
                .generateKey(
                  _algorithm.toJS,
                  false,
                  ['sign'.toJS, 'verify'.toJS].toJS,
                )
                .toDart)
            as _KeyPair;
    final raw = await subtle.exportKey('raw', pair.publicKey).toDart;
    return _nonExtractable(
      _StoredKey(
        privateKey: pair.privateKey,
        publicKey: base64UrlNoPadding(
          (raw as JSArrayBuffer).toDart.asUint8List(),
        ),
        registration: const Uuid().v7(),
      ),
    );
  }

  Future<_StoredKey> _save(
    IDBDatabase db,
    JSString scope,
    _StoredKey created,
    String? replacing,
  ) async {
    // Check and write in one transaction so concurrent tabs use the same key.
    final transaction = db.transaction(_store.toJS, 'readwrite');
    final store = transaction.objectStore(_store);
    final done = Completer<_StoredKey>();
    var selected = created;
    transaction.oncomplete = ((Event _) => done.complete(selected)).toJS;
    transaction.onabort = ((Event _) {
      done.completeError(StateError('Could not store the browser QR key'));
    }).toJS;
    final read = store.get(scope);
    read.onsuccess = ((Event _) {
      try {
        final saved = read.result as _StoredKey?;
        if (saved != null && saved.registration != replacing) {
          selected = _nonExtractable(saved);
        } else {
          store.put(created, scope);
        }
      } on Object {
        transaction.abort();
      }
    }).toJS;
    return done.future;
  }
}

Future<JSAny?> _result(IDBRequest request) {
  final done = Completer<JSAny?>();
  request.onsuccess = ((Event _) => done.complete(request.result)).toJS;
  request.onerror = ((Event _) {
    done.completeError(StateError('Could not read the browser QR key'));
  }).toJS;
  return done.future;
}
