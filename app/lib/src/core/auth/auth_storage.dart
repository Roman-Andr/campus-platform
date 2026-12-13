import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fresh_dio/fresh_dio.dart';
import 'package:uuid/uuid.dart';

import 'account_restriction.dart';
import 'auth_token.dart';

/// Shared by the authentication and QR adapters. The macOS login Keychain
/// supports ad-hoc signed builds without a Keychain Sharing entitlement.
const campusSecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);

/// Keeps the refresh token and the device ID in the secure storage of the
/// platform (ТЗ п. 5.5.4): on Android they are encrypted with a key held by
/// Android Keystore, on desktop — in the system secret store.
///
/// The access token lives only in memory: it expires in minutes and is
/// refreshed after a restart.
class AuthStorage implements TokenStorage<AuthToken> {
  AuthStorage(
    this._storage, {
    this.isWeb = false,
    String Function()? newDeviceId,
    this.onRestrictionChanged,
    this.clearSessionData,
  }) : _newDeviceId = newDeviceId ?? const Uuid().v7;

  static const refreshTokenKey = 'auth.refresh_token';
  static const deviceIdKey = 'auth.device_id';
  static const cacheNamespaceKey = 'auth.cache_namespace';

  final bool isWeb;
  final FlutterSecureStorage _storage;
  final String Function() _newDeviceId;
  final void Function(AccountRestriction?)? onRestrictionChanged;
  final Future<void> Function()? clearSessionData;
  AuthToken? _current;

  AuthToken? get current => _current;
  final _identities = StreamController<Object?>.broadcast();

  /// Only account/session-epoch transitions, never tokens or ordinary refresh.
  Stream<Object?> get sessionIdentityChanges => _identities.stream;

  void dispose() => unawaited(_identities.close());

  void _setCurrent(AuthToken? token) {
    final previous = _current?.sessionIdentity;
    _current = token;
    final next = token?.sessionIdentity;
    if (!identical(previous, next) && !_identities.isClosed) {
      _identities.add(next);
    }
  }

  Future<void> _writes = Future.value();
  Future<String>? _deviceId;
  Future<String>? _cacheNamespace;

  @override
  Future<AuthToken?> read() async {
    if (isWeb) return _current;
    final saved = await _storage.read(key: refreshTokenKey);
    if (saved == null) return null;
    // Existing sessions store the refresh token as a plain string.
    if (!saved.startsWith('{')) return AuthToken.restored(saved);
    try {
      final json = jsonDecode(saved) as Map<String, dynamic>;
      return AuthToken.restored(
        json['refresh'] as String,
        restriction: switch (json['restriction']) {
          final Map<String, dynamic> data => AccountRestriction.fromJson(data),
          _ => null,
        },
        cityTimezone: json['cityTimezone'] as String?,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> write(AuthToken token) {
    _setCurrent(token);
    return rememberRestriction(token, token.restriction);
  }

  /// Updates the current token's cached restriction without rotating it.
  Future<void> rememberRestriction(
    AuthToken token,
    AccountRestriction? restriction,
  ) {
    if (!identical(_current, token)) return Future.value();
    onRestrictionChanged?.call(restriction);
    if (isWeb) return Future.value();
    return _enqueue(() async {
      await cacheNamespace();
      // Keep the city time zone and restriction bound to this credential.
      final saved = restriction == null && token.cityTimezone == null
          ? token.refresh
          : jsonEncode({
              'refresh': token.refresh,
              'restriction': ?restriction,
              'cityTimezone': ?token.cityTimezone,
            });
      await _storage.write(key: refreshTokenKey, value: saved);
    });
  }

  @override
  Future<void> delete() {
    _setCurrent(null);
    onRestrictionChanged?.call(null);
    if (isWeb) return Future.value();
    return _enqueue(() async {
      await _storage.delete(key: refreshTokenKey);
      await _storage.delete(key: cacheNamespaceKey);
      _cacheNamespace = null;
      await clearSessionData?.call();
    });
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.onError<Object>((_, _) {});
    return result;
  }

  /// Random local session identity, stable across refresh-token rotations.
  /// Deleting credentials also detaches all cached data of that session.
  Future<String> cacheNamespace() {
    if (isWeb) {
      final sessionId = _current?.webSessionId;
      if (sessionId == null) {
        return Future.error(
          StateError('No authenticated web cache namespace.'),
        );
      }
      return Future.value(sessionId);
    }
    return _cacheNamespace ??= _loadCacheNamespace().catchError((Object error) {
      _cacheNamespace = null;
      throw error;
    });
  }

  Future<String> _loadCacheNamespace() async {
    final saved = await _storage.read(key: cacheNamespaceKey);
    if (saved != null) return saved;
    final created = const Uuid().v7();
    await _storage.write(key: cacheNamespaceKey, value: created);
    return created;
  }

  /// Identifier of this installation that the server binds sessions to.
  ///
  /// Created once and kept after sign-out, so signing in again on the same
  /// device replaces the previous session instead of adding one.
  Future<String> deviceId() =>
      _deviceId ??= _loadDeviceId().catchError((Object error) {
        _deviceId = null; // Read again next time.
        throw error;
      });

  /// Older web builds used the native token format. Remove it without
  /// reading or exchanging that credential.
  Future<void> removeLegacyWebCredentials() async {
    try {
      await _storage.delete(key: refreshTokenKey);
      await _storage.delete(key: cacheNamespaceKey);
    } on Object {
      // Browser storage can be entirely disabled.
    }
  }

  Future<String> _loadDeviceId() async {
    if (isWeb) {
      final created = _newDeviceId();
      try {
        final saved = await _storage.read(key: deviceIdKey);
        if (saved != null) return saved;
        await _storage.write(key: deviceIdKey, value: created);
      } on Object {
        // Keep this tab usable for as long as it remains open.
      }
      return created;
    }
    final saved = await _storage.read(key: deviceIdKey);
    if (saved != null) return saved;
    final created = _newDeviceId();
    await _storage.write(key: deviceIdKey, value: created);
    return created;
  }
}
