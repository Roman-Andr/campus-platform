import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:fresh_dio/fresh_dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../api/api_client.dart';
import '../telegram/telegram_mini_app.dart';
import 'auth_session.dart';
import 'auth_storage.dart';
import 'auth_token.dart';
import 'cookie_session.dart';

part 'auth_service.g.dart';

/// Signing in with a code from an e-mail and signing out (ТЗ п. 5.1.1,
/// модуль 1).
class AuthService {
  AuthService(
    this._api,
    this._session,
    this._storage, {
    this._beforeSignOut,
    this._telegramLinkData,
    this._onTelegramLink,
  });

  final AuthenticationClient _api;
  final Fresh<AuthToken> _session;
  final AuthStorage _storage;
  final Future<void> Function()? _beforeSignOut;
  final String? Function()? _telegramLinkData;
  final void Function()? _onTelegramLink;

  /// Asks the server to e-mail a sign-in code to [email].
  Future<void> requestCode(String email) =>
      _api.requestSignInCode(body: EmailInput(email: email));

  /// Signs in with [code]; a new user also gives the names.
  ///
  /// Throws a `registration_required` problem when the address has no
  /// account yet and the names are missing.
  Future<UserOutput> signIn({
    required String email,
    required String code,
    String? firstName,
    String? lastName,
    List<String>? acceptedDocumentIds,
    String? crossBorderDocumentId,
    bool linkTelegram = false,
  }) {
    Future<UserOutput> signInDevice() async {
      final body = SignInInput(
        email: email,
        code: code,
        deviceId: await _storage.deviceId(),
        firstName: firstName,
        lastName: lastName,
        acceptedDocumentIds: acceptedDocumentIds,
        crossBorderDocumentId: crossBorderDocumentId,
      );
      final AuthToken token;
      final UserOutput user;
      if (_storage.isWeb) {
        final initData = linkTelegram ? _telegramLinkData?.call() : null;
        final tokens = await _api.webSignIn(
          body: WebSignInInput(
            email: body.email,
            code: body.code,
            deviceId: body.deviceId,
            firstName: body.firstName,
            lastName: body.lastName,
            acceptedDocumentIds: body.acceptedDocumentIds,
            crossBorderDocumentId: body.crossBorderDocumentId,
            telegramInitData: initData,
          ),
          options: cookieSessionOptions(),
        );
        if (initData != null) _onTelegramLink?.call();
        token = AuthToken.web(tokens, clock.now());
        user = tokens.user;
      } else {
        final tokens = await _api.signIn(body: body);
        token = AuthToken.issued(tokens, clock.now());
        user = tokens.user;
      }
      if (await _session.token != null) await _session.clearToken();
      await _session.setToken(token);
      return user;
    }

    return _storage.isWeb ? withCookieSession(signInDevice) : signInDevice();
  }

  /// Ends the session on the server and forgets the tokens.
  ///
  /// A web sign-out needs a server response to remove the HttpOnly cookie.
  /// Throws on failure so the caller can show an error and allow retrying.
  Future<void> signOut() async {
    if (_storage.isWeb) {
      await withCookieSession(() async {
        await _api.webSignOut(
          body: WebDeviceInput(deviceId: await _storage.deviceId()),
          options: cookieSessionOptions(),
        );
        await _session.clearToken();
      });
      return;
    }

    try {
      await _beforeSignOut?.call();
      await _api.signOut();
    } on DioException {
      // Nothing to do: the tokens are removed below either way.
    } finally {
      await _session.clearToken();
    }
  }
}

/// Lets platform features clear device state before the session is revoked.
final beforeSignOutProvider = Provider<Future<void> Function()?>((ref) => null);

@Riverpod(keepAlive: true)
AuthService authService(Ref ref) => AuthService(
  ref.watch(campusApiProvider).authentication,
  ref.watch(authSessionProvider),
  ref.watch(authStorageProvider),
  beforeSignOut: ref.watch(beforeSignOutProvider),
  telegramLinkData: () => ref.read(telegramLinkOfferProvider)
      ? ref.read(telegramMiniAppProvider)?.initData
      : null,
  onTelegramLink: () => ref.read(telegramLinkOfferProvider.notifier).dismiss(),
);
