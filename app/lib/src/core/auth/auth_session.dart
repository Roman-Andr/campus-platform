import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fresh_dio/fresh_dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../api/interceptors.dart' show idempotencyKeyHeader;
import '../api/private_document_request.dart' show explicitPrivateRequestExtra;
import '../telegram/telegram_mini_app.dart';
import 'account_restriction.dart';
import 'auth_config.dart';
import 'auth_storage.dart';
import 'auth_token.dart';
import 'cookie_session.dart';

export 'package:fresh_dio/fresh_dio.dart' show AuthenticationStatus;

part 'auth_session.g.dart';

/// Extra of generated operations that require an access token.
const securityExtra = 'openapi.security';

@Riverpod(keepAlive: true)
FlutterSecureStorage secureStorage(Ref ref) => campusSecureStorage;

final clearNativeSessionDataProvider = Provider<Future<void> Function()?>(
  (ref) => null,
);

@Riverpod(keepAlive: true)
AuthStorage authStorage(Ref ref) {
  final storage = AuthStorage(
    ref.watch(secureStorageProvider),
    isWeb: kIsWeb,
    clearSessionData: ref.watch(clearNativeSessionDataProvider),
    onRestrictionChanged: ref.read(accountRestrictionProvider.notifier).update,
  );
  ref.onDispose(storage.dispose);
  return storage;
}

/// The session of the signed-in user: adds the access token to requests
/// that need it and refreshes it.
///
/// [Fresh] queues requests while a refresh is in flight, so any number of
/// concurrent requests with an expired token cause one refresh. A rejected
/// refresh token (the session was revoked or its chain was reused) signs
/// the user out. A confirmed block can still be shown before the next sign-in.
@Riverpod(keepAlive: true)
Fresh<AuthToken> authSession(Ref ref) {
  final storage = ref.watch(authStorageProvider);
  final margin = ref.watch(authConfigProvider).refreshMargin;
  final refreshKeys = Expando<String>();
  late final Fresh<AuthToken> session;
  session = Fresh<AuthToken>(
    tokenStorage: storage,
    httpClient: ref.watch(authRefreshDioProvider),
    tokenHeader: (token) => {'Authorization': 'Bearer ${token.accessToken}'},
    // Generated operations declare their security; public ones such as
    // sign-in must not get a token or trigger a refresh.
    isTokenRequired: (options) => options.extra.containsKey(securityExtra),
    shouldRefreshBeforeRequest: (options, token) =>
        token != null && token.needsRefresh(clock.now(), margin),
    shouldRefresh: (response) =>
        response != null &&
        response.statusCode == 401 &&
        response.requestOptions.extra[explicitPrivateRequestExtra] != true,
    refreshToken: (token, client) async {
      try {
        if (token == null) throw RevokeTokenException();
        final headers = {
          idempotencyKeyHeader: refreshKeys[token] ??= const Uuid().v7(),
        };
        final api = AuthenticationClient(client);
        final AuthToken refreshed;
        if (storage.isWeb) {
          refreshed = await withCookieSession(() async {
            if (!identical(storage.current, token)) {
              throw DioException.requestCancelled(
                requestOptions: RequestOptions(),
                reason: 'The session changed before refresh.',
              );
            }
            return _refreshWeb(api, storage, previous: token, headers: headers);
          });
          // Another tab may have started a different session on this origin.
          if (refreshed.webSessionId != token.webSessionId &&
              identical(await session.token, token)) {
            throw RevokeTokenException();
          }
        } else {
          final tokens = await api.refreshTokens(
            body: RefreshInput(
              refreshToken: token.refresh,
              deviceId: await storage.deviceId(),
            ),
            options: Options(headers: headers),
          );
          refreshed = AuthToken.issued(
            tokens,
            clock.now(),
            sessionIdentity: token.sessionIdentity,
          );
        }
        if (identical(await session.token, token)) return refreshed;
      } on DioException catch (error) {
        if (identical(await session.token, token)) {
          switch (ApiFailure.from(error)) {
            case ProblemFailure(
              status: 403,
              code: ProblemCode.accountBlocked,
              :final problem,
            ):
              ref
                  .read(revokedAccountRestrictionProvider.notifier)
                  .update(
                    AccountRestriction(
                      reason: problem.detail ?? '',
                      endsAt: problem.availableAt,
                      cityTimezone:
                          token?.cityTimezone ??
                          token?.restriction?.cityTimezone,
                    ),
                  );
              throw RevokeTokenException();
            case ProblemFailure(status: 401):
              throw RevokeTokenException();
            default:
              rethrow;
          }
        }
      }
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(),
        reason: 'The session changed during refresh.',
      );
    },
  );
  ref.onDispose(session.close);
  return session;
}

/// Whether a user is signed in on this device.
///
/// The saved session is read here and handed to [Fresh] explicitly: its own
/// initial read reports the status through a stream that can drop it, and
/// requests would then wait for a token forever.
@Riverpod(keepAlive: true)
class AuthStatus extends _$AuthStatus {
  @override
  Future<AuthenticationStatus> build() async {
    final session = ref.watch(authSessionProvider);
    final storage = ref.watch(authStorageProvider);
    final refresh = storage.isWeb ? ref.watch(authRefreshDioProvider) : null;
    final initData = storage.isWeb
        ? ref.watch(telegramMiniAppProvider)?.initData
        : null;
    final saved = refresh == null
        ? await storage.read()
        : await withCookieSession(() async {
            await storage.removeLegacyWebCredentials();
            try {
              final api = AuthenticationClient(refresh);
              if (initData == null || initData.isEmpty) {
                return await _refreshWeb(api, storage);
              }
              return await _restoreTelegram(
                api,
                storage,
                initData,
                onUnlinked: () {
                  if (ref.mounted) {
                    ref.read(telegramLinkOfferProvider.notifier).show();
                  }
                },
              );
            } on DioException catch (error) {
              if (ApiFailure.from(error) case ProblemFailure(
                status: 403,
                code: ProblemCode.accountBlocked,
                :final problem,
              )) {
                ref
                    .read(revokedAccountRestrictionProvider.notifier)
                    .update(
                      AccountRestriction(
                        reason: problem.detail ?? '',
                        endsAt: problem.availableAt,
                      ),
                    );
              }
              // A missing cookie or failed request must not prevent startup.
              return null;
            }
          });
    await session.setToken(saved);
    final changes = session.authenticationStatus.listen((status) {
      if (status != AuthenticationStatus.initial) state = AsyncData(status);
    });
    ref.onDispose(changes.cancel);
    return saved == null
        ? AuthenticationStatus.unauthenticated
        : AuthenticationStatus.authenticated;
  }
}

Future<AuthToken> _refreshWeb(
  AuthenticationClient api,
  AuthStorage storage, {
  AuthToken? previous,
  Map<String, Object?>? headers,
  String? telegramInitData,
}) async {
  final tokens = await api.webRefresh(
    body: WebRefreshInput(
      deviceId: await storage.deviceId(),
      telegramInitData: telegramInitData,
    ),
    options: cookieSessionOptions(headers: headers),
  );
  return AuthToken.web(
    tokens,
    clock.now(),
    sessionIdentity: previous?.sessionIdentity,
  );
}

Future<AuthToken?> _restoreTelegram(
  AuthenticationClient api,
  AuthStorage storage,
  String initData, {
  required void Function() onUnlinked,
}) async {
  try {
    final tokens = await api.telegramSignIn(
      body: TelegramSignInInput(
        deviceId: await storage.deviceId(),
        initData: initData,
      ),
      options: cookieSessionOptions(),
    );
    return AuthToken.web(tokens, clock.now());
  } on DioException catch (error) {
    switch (ApiFailure.from(error)) {
      case ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.telegramAccountUnlinked),
      ):
        onUnlinked();
        return null;
      case ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.telegramLaunchReplayed),
      ):
        // A reload can keep its cookie session only for the linked account.
        return _refreshWeb(api, storage, telegramInitData: initData);
      case ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.telegramSignInDisabled),
      ):
        return _refreshWeb(api, storage);
      default:
        rethrow;
    }
  }
}
