import 'package:dio/dio.dart';

import 'cookie_session_stub.dart'
    if (dart.library.js_interop) 'cookie_session_web.dart';

/// Serialize operations that can replace the same rotating browser cookie.
Future<T> withCookieSession<T>(Future<T> Function() operation) =>
    lockCookieSession(operation);

/// Let the browser supply Origin and manage the HttpOnly cookie. Only the
/// cookie endpoints opt into credentials for a configured cross-origin API.
Options cookieSessionOptions({Map<String, Object?>? headers}) =>
    Options(headers: headers, extra: const {'withCredentials': true});
