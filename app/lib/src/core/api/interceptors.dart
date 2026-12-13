import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:uuid/uuid.dart';

import '../auth/auth_session.dart' show securityExtra;
import '../auth/auth_token.dart';
import 'api_failure.dart';
import 'client_info.dart';
import 'generated/campus_api.dart' show ProblemCode;
import 'private_document_request.dart';

const platformHeader = 'X-Client-Platform';
const versionHeader = 'X-Client-Version';
const idempotencyKeyHeader = 'Idempotency-Key';
const readOnlyRequest = 'campus.read-only';

/// Methods that change data and carry an [idempotencyKeyHeader].
const mutatingMethods = {'POST', 'PUT', 'PATCH', 'DELETE'};

/// Adds the client platform, version and interface language to every
/// request (ТЗ п. 4.6).
class ClientHeadersInterceptor extends Interceptor {
  ClientHeadersInterceptor(this._client, this._language);

  final ClientInfo _client;

  /// Language code of the interface, for messages of the server.
  final String Function() _language;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.headers[platformHeader] = _client.platform.value;
    options.headers[versionHeader] = _client.version;
    options.headers['Accept-Language'] = _language();
    handler.next(options);
  }
}

/// Gives every mutating request an `Idempotency-Key` (UUIDv7).
///
/// The key is stored in the request options, so a repeat of the same
/// request after a network failure (see [retryInterceptor]) sends the same
/// key and the server applies the operation once. A key passed by the
/// caller is kept: an operation repeated by the user, e.g. after the app
/// restarted, reuses the key saved with it.
class IdempotencyKeyInterceptor extends Interceptor {
  IdempotencyKeyInterceptor({String Function()? generate})
    : _generate = generate ?? const Uuid().v7;

  final String Function() _generate;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final hasKey = options.headers.keys.any(
      (name) => name.toLowerCase() == idempotencyKeyHeader.toLowerCase(),
    );
    if (mutatingMethods.contains(options.method.toUpperCase()) &&
        options.extra[readOnlyRequest] != true &&
        !hasKey) {
      options.headers[idempotencyKeyHeader] = _generate();
    }
    handler.next(options);
  }
}

/// Repeats requests that failed on the way to or from the server.
///
/// Mutating requests are repeated too: their idempotency key makes this
/// safe. Server errors with a response are not repeated, except the
/// statuses of an overloaded or restarting server. A rate limit that asks
/// to wait longer than the next delay is not repeated: the attempt would
/// fail again and count against the limit.
RetryInterceptor retryInterceptor(
  Dio dio,
  List<Duration> delays,
) => RetryInterceptor(
  dio: dio,
  retries: delays.length,
  retryDelays: delays,
  retryEvaluator: (error, attempt) =>
      !error.requestOptions.extra.containsKey(privateDocumentRequestExtra) &&
      switch (error.type) {
        DioExceptionType.connectionError ||
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => true,
        DioExceptionType.badResponse => switch (error.response?.statusCode) {
          408 || 502 || 503 || 504 => true,
          429 => switch (ApiFailure.from(error)) {
            ProblemFailure(
              code: ProblemCode.confirmationCodeAttemptsExceeded,
            ) =>
              false,
            _ => _waitFits(retryAfterOf(error.response), delays[attempt - 1]),
          },
          _ => false,
        },
        _ => false,
      },
);

bool _waitFits(Duration? retryAfter, Duration delay) =>
    retryAfter == null || retryAfter <= delay;

/// Reports the outcome of requests: whether the server is reachable and
/// whether this client version is still supported.
class ApiStatusInterceptor extends Interceptor {
  ApiStatusInterceptor({
    required this.onReachable,
    required this.onUnreachable,
    required this.onUpdateRequired,
  });

  final void Function() onReachable;
  final void Function() onUnreachable;
  final void Function(String? minVersion) onUpdateRequired;

  @override
  void onResponse(
    Response<Object?> response,
    ResponseInterceptorHandler handler,
  ) {
    onReachable();
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.response != null) onReachable();
    switch (ApiFailure.from(err)) {
      case UpdateRequiredFailure(:final minVersion):
        onUpdateRequired(minVersion);
      case NetworkFailure() when _unreachable(err.type):
        onUnreachable();
      default:
    }
    handler.next(err);
  }

  static bool _unreachable(DioExceptionType type) =>
      type == DioExceptionType.connectionError ||
      type == DioExceptionType.connectionTimeout;
}

/// Keeps a retry bound to the original login and observes blocked responses.
class SessionAccessInterceptor extends Interceptor {
  SessionAccessInterceptor({
    required this.currentToken,
    required this.onBlocked,
  });

  static const _session = 'campus.session';

  /// Preserve the captured login across queues, credentials refresh and retry.
  static Map<String, Object> bindSession(Object identity) => {
    _session: identity,
  };

  static bool permitsPrivateDocument(
    RequestOptions options,
    AuthToken? token, {
    required bool requireBearer,
  }) =>
      options.extra.containsKey(securityExtra) &&
      options.extra[_session] != null &&
      token != null &&
      identical(options.extra[_session], token.sessionIdentity) &&
      (!requireBearer ||
          options.headers['Authorization'] == 'Bearer ${token.accessToken}');

  final AuthToken? Function() currentToken;
  final Future<void> Function(AuthToken, ProblemFailure) onBlocked;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (options.extra.containsKey(privateDocumentRequestExtra)) {
      if (!permitsPrivateDocument(
        options,
        currentToken(),
        requireBearer: false,
      )) {
        _cancel(options, handler);
      } else {
        handler.next(options);
      }
      return;
    }
    if (!options.extra.containsKey(securityExtra)) {
      handler.next(options);
      return;
    }
    final token = currentToken();
    final original = options.extra[_session];
    if (original != null && !identical(original, token?.sessionIdentity)) {
      _cancel(options, handler);
      return;
    }
    options.extra[_session] = token?.sessionIdentity;
    handler.next(options);
  }

  /// Fresh may have awaited another request or rotated the credentials.
  void verifyAuthorization(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) {
    if (options.extra.containsKey(privateDocumentRequestExtra)) {
      if (!permitsPrivateDocument(
        options,
        currentToken(),
        requireBearer: true,
      )) {
        _cancel(options, handler);
      } else {
        handler.next(options);
      }
      return;
    }
    final authorization = options.headers['Authorization'];
    if (options.extra.containsKey(securityExtra) && authorization != null) {
      final token = currentToken();
      final original = options.extra[_session];
      if ((original != null && !identical(original, token?.sessionIdentity)) ||
          authorization != 'Bearer ${token?.accessToken}') {
        _cancel(options, handler);
        return;
      }
      options.extra[_session] = token?.sessionIdentity;
    }
    handler.next(options);
  }

  void _cancel(RequestOptions options, RequestInterceptorHandler handler) =>
      handler.reject(
        DioException.requestCancelled(
          requestOptions: options,
          reason: 'The session changed before the request was sent.',
        ),
      );

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (ApiFailure.from(err) case final ProblemFailure failure
        when failure.status == 403 &&
            failure.code == ProblemCode.accountBlocked) {
      final token = currentToken();
      if (token != null &&
          identical(
            err.requestOptions.extra[_session],
            token.sessionIdentity,
          ) &&
          err.requestOptions.headers['Authorization'] ==
              'Bearer ${token.accessToken}') {
        try {
          await onBlocked(token, failure);
        } on Exception {
          // The in-memory restriction still applies if secure storage fails.
        }
      }
    }
    handler.next(err);
  }
}

/// The authorization probe handles consent without opening the consent UI.
const skipConsentGateExtra = 'campus.skipConsentGate';

/// Holds authenticated operations until the current documents are accepted.
/// Registration has no session yet and handles stale documents in its form.
class ConsentInterceptor extends Interceptor {
  ConsentInterceptor(this.dio, this.requireConsent, {this.currentToken});

  final Dio dio;
  final Future<bool> Function() requireConsent;
  final AuthToken? Function()? currentToken;

  bool _mayRequestConsent(RequestOptions options) =>
      !options.extra.containsKey(privateDocumentRequestExtra) ||
      SessionAccessInterceptor.permitsPrivateDocument(
        options,
        currentToken?.call(),
        requireBearer: true,
      );

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final failure = ApiFailure.from(err);
    if (err.response?.statusCode != 403 ||
        failure is! ProblemFailure ||
        failure.code != ProblemCode.consentRequired ||
        !err.requestOptions.extra.containsKey(securityExtra) ||
        err.requestOptions.extra[skipConsentGateExtra] == true ||
        !_mayRequestConsent(err.requestOptions)) {
      handler.next(err);
      return;
    }
    if (!await requireConsent() || !_mayRequestConsent(err.requestOptions)) {
      handler.next(err);
      return;
    }
    try {
      handler.resolve(await dio.fetch<Object?>(err.requestOptions));
    } on DioException catch (error) {
      handler.next(error);
    }
  }
}
