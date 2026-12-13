import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/consents/application/consents.dart';
import '../../features/settings/application/settings_controller.dart';
import '../auth/account_restriction.dart';
import '../auth/auth_session.dart';
import '../l10n/l10n.dart';
import 'api_config.dart';
import 'api_failure.dart';
import 'client_info.dart';
import 'client_update.dart';
import 'generated/campus_api.dart';
import 'interceptors.dart';
import 'network_status.dart';
import 'streaming_adapter.dart';

export 'api_failure.dart';
export 'generated/campus_api.dart';

part 'api_client.g.dart';

/// Builds the HTTP client shared by all API calls.
///
/// Interceptors run in order: client headers, idempotency key, repeats
/// after network failures, status reporting of the final outcome, then
/// [auth] — the access token and its refresh.
Dio createApiDio({
  required ApiConfig config,
  required ClientInfo client,
  required String Function() language,
  required ApiStatusInterceptor status,
  HttpClientAdapter? adapter,
  Interceptor? auth,
  SessionAccessInterceptor? access,
}) {
  final dio = _createTransport(config, client, language, adapter);
  dio.interceptors.addAll([
    IdempotencyKeyInterceptor(),
    retryInterceptor(dio, config.retryDelays),
    status,
    ?access,
    ?auth,
    if (access != null)
      InterceptorsWrapper(onRequest: access.verifyAuthorization),
  ]);
  return dio;
}

Dio _createTransport(
  ApiConfig config,
  ClientInfo client,
  String Function() language,
  HttpClientAdapter? adapter,
) {
  final dio = Dio(
    BaseOptions(
      baseUrl: config.baseUrl.toString(),
      connectTimeout: config.connectTimeout,
      receiveTimeout: config.receiveTimeout,
    ),
  );
  useStreamingTransport(dio, adapter);
  dio.interceptors.add(ClientHeadersInterceptor(client, language));
  return dio;
}

/// Confirms support through the public, version-gated reference API.
/// This transport has no session or network status side effects.
Future<void> checkInstalledClientVersion(Ref ref, CancelToken cancel) async {
  final dio = _createTransport(
    ref.read(apiConfigProvider),
    ref.read(clientInfoProvider),
    () => _language(ref),
    ref.read(apiHttpAdapterProvider),
  );
  try {
    await CampusApi(dio).university.listCities(
      cancelToken: cancel,
      options: Options(
        headers: {'Cache-Control': 'no-cache, no-store'},
        followRedirects: false,
      ),
    );
  } finally {
    dio.close();
  }
}

/// Transport of requests; tests override it to answer without a server.
@Riverpod(keepAlive: true)
HttpClientAdapter? apiHttpAdapter(Ref ref) => null;

/// Client of all API calls; it signs requests that need authentication.
@Riverpod(keepAlive: true)
Dio apiDio(Ref ref) {
  final dio = createAppDio(ref, auth: ref.watch(authSessionProvider));
  if (!kIsWeb) {
    dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final path = request.uri.path;
          final assistant = path.startsWith('/api/v1/me/assistant/');
          final onlineMutation =
              request.method != 'GET' &&
              (path.startsWith('/api/v1/listings/') ||
                  path.startsWith('/api/v1/resources/') ||
                  path.startsWith('/api/v1/me/resource-bookings/')) &&
              !path.endsWith('/qr/offline');
          // Explicit retries can check an unreachable API while the device
          // still has a network. Ordinary actions use the screen's status.
          final disconnected =
              ref.read(networkAvailabilityProvider).value == false;
          if (onlineMutation && disconnected ||
              assistant && !ref.read(networkStatusProvider)) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.cancel,
                error: const NetworkFailure(),
              ),
            );
            return;
          }
          handler.next(request);
        },
      ),
    );
  }
  dio.interceptors.add(
    ConsentInterceptor(
      dio,
      () => ref.read(consentGateProvider.notifier).require(),
      currentToken: () => ref.read(authStorageProvider).current,
    ),
  );
  ref.onDispose(dio.close);
  return dio;
}

/// Client without authentication: refreshes tokens and repeats the
/// request that the expired access token failed.
@Riverpod(keepAlive: true)
Dio authRefreshDio(Ref ref) {
  final dio = createAppDio(ref);
  ref.onDispose(dio.close);
  return dio;
}

/// Builds a client of the app's API configuration.
Dio createAppDio(Ref ref, {Interceptor? auth}) {
  final network = ref.read(networkStatusProvider.notifier);
  final update = ref.read(clientUpdateRequiredProvider.notifier);
  final storage = ref.watch(authStorageProvider);
  return createApiDio(
    config: ref.watch(apiConfigProvider),
    client: ref.watch(clientInfoProvider),
    language: () => _language(ref),
    status: ApiStatusInterceptor(
      onReachable: network.reachable,
      onUnreachable: network.unreachable,
      onUpdateRequired: update.require,
    ),
    adapter: ref.watch(apiHttpAdapterProvider),
    auth: auth,
    access: SessionAccessInterceptor(
      currentToken: () => storage.current,
      onBlocked: (token, failure) {
        final prior = ref.read(accountRestrictionProvider);
        final reason = failure.problem.detail ?? prior?.reason ?? '';
        final endsAt = failure.problem.availableAt;
        final sameDecision = prior?.reason == reason && prior?.endsAt == endsAt;
        return storage.rememberRestriction(
          token,
          AccountRestriction(
            reason: reason,
            endsAt: endsAt,
            decisionId: sameDecision ? prior?.decisionId : null,
            cityTimezone: token.cityTimezone ?? prior?.cityTimezone,
          ),
        );
      },
    ),
  );
}

/// Generated client of the Campus API.
@Riverpod(keepAlive: true)
CampusApi campusApi(Ref ref) => CampusApi(ref.watch(apiDioProvider));

/// Language of the interface as the app resolves it: the chosen one, or
/// the device language when supported, otherwise English.
String _language(Ref ref) {
  final chosen = ref.read(settingsControllerProvider).value?.language.locale;
  final locale =
      chosen ??
      basicLocaleListResolution(
        WidgetsBinding.instance.platformDispatcher.locales,
        AppLocalizations.supportedLocales,
      );
  return locale.languageCode;
}
