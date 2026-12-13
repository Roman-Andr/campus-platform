import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_config.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:dio/dio.dart';

/// Configuration for tests: no delays between repeated attempts.
final testApiConfig = ApiConfig(
  baseUrl: Uri.parse('https://campus.test'),
  downloadUrl: Uri.parse('https://campus.test/download'),
  connectTimeout: const Duration(seconds: 1),
  receiveTimeout: const Duration(seconds: 1),
  retryDelays: const [Duration.zero, Duration.zero, Duration.zero],
);

const testClientInfo = ClientInfo(
  platform: ClientPlatformValue.android,
  version: '0.1.0',
);

/// A request as it reached the network.
class SentRequest {
  SentRequest(RequestOptions options)
    : method = options.method,
      path = options.path,
      uri = options.uri,
      headers = Map.of(options.headers),
      query = Map.of(options.queryParameters),
      data = options.data;

  final String method;
  final String path;
  final Uri uri;
  final Map<String, Object?> headers;
  final Map<String, Object?> query;
  final Object? data;

  /// The JSON body as sent by the generated client.
  Map<String, Object?> get json =>
      jsonDecode(data! as String) as Map<String, Object?>;
}

typedef Reply = ResponseBody Function(RequestOptions options);

/// Answers requests with queued replies instead of a server; once the
/// queue is empty, every request gets the last reply.
///
/// `GET /api/v1/me` is answered with [me] (a filled profile by default)
/// without taking a queued reply, unless [me] is `null`.
class FakeHttpAdapter implements HttpClientAdapter {
  FakeHttpAdapter({
    this.me = const {...userJson, ...filledProfileJson},
    this.documents = consentDocumentsJson,
    this.consentHistory = const {'items': <Object?>[], 'next_page': null},
    this.categories = const {
      'items': [
        {'id': 'category-items', 'code': 'items', 'name': 'Items'},
      ],
    },
    this.feed = const {'items': <Object?>[], 'next_page': null},
    this.notifications = const {
      'items': <Object?>[],
      'next_page': null,
      'unread_count': 0,
    },
    this.photos = const {'items': <Object?>[]},
    this.skills = const {'can': <Object?>[], 'wants': <Object?>[]},
    this.skillMatches = const {'items': <Object?>[], 'next_page': null},
    this.blocks = const {'items': <Object?>[], 'next_page': null},
    this.chatReactions = const {'items': <Object?>[]},
    this.photo,
    this.telegramBot = const {
      'enabled': false,
      'linked': false,
      'consent_allowed': false,
      'confirmation_pending': false,
    },
    this.accountDeletionStatus = const {
      'scheduled_at': null,
      'postponed': false,
    },
  });

  /// Answer to every `GET /api/v1/listings/{id}/photos`; `null` passes
  /// those requests to the queued replies.
  Map<String, Object?>? photos;

  /// Answer to `GET /api/v1/me/skills`; `null` passes those requests to
  /// the queued replies.
  Map<String, Object?>? skills;

  /// Background skill suggestions. Set to null to handle and record requests.
  final Map<String, Object?>? skillMatches;

  /// Answer to `GET /api/v1/me/blocks`; an empty blacklist by default, so
  /// opening a chat does not need a queued reply. `null` passes the request
  /// to the queued replies.
  Map<String, Object?>? blocks;

  /// Default empty reactions; null lets a transport test inspect the request.
  final Map<String, Object?>? chatReactions;

  /// The profile photo `GET /api/v1/me/photo` returns; `null`: none (404).
  Map<String, Object?>? photo;

  /// Set to null to route Telegram channel status through queued replies.
  final Map<String, Object?>? telegramBot;

  /// Set to null to exercise the account deletion endpoint with queued replies.
  final Map<String, Object?>? accountDeletionStatus;

  List<Map<String, Object?>>? documents;
  Map<String, Object?>? consentHistory;

  Map<String, Object?>? feed;
  Map<String, Object?>? categories;

  /// Answer to `GET /api/v1/notifications`; an empty inbox by default, so
  /// the badge of the home screen does not need a queued reply. `null`
  /// passes those requests to the queued replies.
  Map<String, Object?>? notifications;

  /// The signed-in user as `GET /api/v1/me` returns it.
  Map<String, Object?>? me;

  final sent = <SentRequest>[];
  final _replies = <Reply>[];
  Reply? _last;

  void reply(int status, [Object? body = const <String, Object?>{}]) =>
      _add((_) => jsonBody(status, body));

  /// Answers every request with [reply], e.g. depending on its path.
  void route(Reply reply) => _add(reply);

  /// Answers with Problem Details.
  void replyProblem(
    int status,
    String code, {
    String? minVersion,
    List<Map<String, Object?>>? errors,
    int? retryAfter,
  }) => _add(
    (_) => problemBody(
      status,
      code,
      minVersion: minVersion,
      errors: errors,
      retryAfter: retryAfter,
    ),
  );

  /// Fails like a dropped connection.
  void failConnection() => _add(
    (options) => throw DioException.connectionError(
      requestOptions: options,
      reason: 'Connection reset by peer',
    ),
  );

  void failTimeout() => _add(
    (options) => throw DioException.receiveTimeout(
      timeout: const Duration(seconds: 1),
      requestOptions: options,
    ),
  );

  void _add(Reply reply) {
    _replies.add(reply);
    _last = reply;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (telegramBot != null &&
        options.method == 'GET' &&
        options.path == '$mePath/telegram-bot') {
      return jsonBody(200, telegramBot);
    }
    if (accountDeletionStatus != null &&
        options.method == 'GET' &&
        options.path == '$mePath/account-deletion') {
      return jsonBody(200, accountDeletionStatus);
    }
    if (options.method == 'GET' && options.path == '$mePath/points') {
      return problemBody(404, 'point_account_not_found');
    }
    if (options.method == 'GET' && options.path == '$mePath/ai/usage') {
      return jsonBody(200, unavailableAiUsage);
    }
    if (skillMatches != null &&
        options.method == 'GET' &&
        options.path == '$mePath/skill-matches') {
      return jsonBody(200, skillMatches);
    }
    if (chatReactions != null &&
        options.method == 'GET' &&
        options.path.startsWith('/api/v1/chats/') &&
        options.path.endsWith('/message-reactions')) {
      return jsonBody(200, chatReactions);
    }
    sent.add(SentRequest(options));
    if (categories != null && options.path == '/api/v1/listings/categories') {
      return jsonBody(200, categories);
    }
    if (feed != null &&
        options.method == 'GET' &&
        options.path == '/api/v1/listings') {
      return jsonBody(200, feed);
    }
    if (notifications != null &&
        options.method == 'GET' &&
        options.path == '/api/v1/notifications') {
      return jsonBody(200, notifications);
    }
    if (photos != null &&
        options.method == 'GET' &&
        options.path.startsWith('/api/v1/listings/') &&
        options.path.endsWith('/photos')) {
      return jsonBody(200, photos);
    }
    if (documents != null && options.path == '/api/v1/documents') {
      return jsonBody(200, documents);
    }
    if (consentHistory != null &&
        options.path == '/api/v1/me/consents/history') {
      return jsonBody(200, consentHistory);
    }
    final me = this.me;
    if (me != null && options.method == 'GET' && options.path == mePath) {
      return jsonBody(200, me);
    }
    if (options.method == 'GET' && options.path == '$mePath/photo') {
      final photo = this.photo;
      return photo == null
          ? problemBody(404, 'not_found')
          : jsonBody(200, photo);
    }
    if (skills != null &&
        options.method == 'GET' &&
        options.path == '$mePath/skills') {
      return jsonBody(200, skills);
    }
    if (blocks != null &&
        options.method == 'GET' &&
        options.path == '$mePath/blocks') {
      return jsonBody(200, blocks);
    }
    final reply = _replies.isEmpty ? _last : _replies.removeAt(0);
    if (reply == null && options.path == '/api/v1/auth/token/refresh') {
      return jsonBody(200, tokensJson(1));
    }
    if (reply == null) throw StateError('No reply for ${options.path}');
    return reply(options);
  }

  @override
  void close({bool force = false}) {}
}

const unavailableAiUsage = {
  'day': '2026-12-04',
  'month': '2026-12-01',
  'daily_requests_remaining': 0,
  'daily_tokens_remaining': 0,
  'monthly_chat_tokens_remaining': 0,
  'monthly_embedding_tokens_remaining': 0,
  'translation_available': false,
};

/// A JSON response with [status].
ResponseBody jsonBody(
  int status, [
  Object? body = const <String, Object?>{},
  Map<String, List<String>> headers = const {},
]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [
      status >= 400 ? 'application/problem+json' : 'application/json',
    ],
    ...headers,
  },
);

/// A Problem Details response.
ResponseBody problemBody(
  int status,
  String code, {
  String? minVersion,
  List<Map<String, Object?>>? errors,
  int? retryAfter,
  Map<String, Object?> extra = const {},
}) => jsonBody(
  status,
  {
    'type': 'urn:problem:campus:$code',
    'title': 'Server title',
    'status': status,
    'detail': 'Server detail',
    'code': code,
    'request_id': 'req-123',
    'min_version': ?minVersion,
    'errors': ?errors,
    ...extra,
  },
  {
    if (retryAfter != null) 'retry-after': ['$retryAfter'],
  },
);

/// Tokens as the server issues them; [n] tells issues apart.
Map<String, Object?> tokensJson(int n, {int expiresIn = 900}) => {
  'access_token': 'access-$n',
  'refresh_token': 'refresh-$n',
  'token_type': 'bearer',
  'expires_in': expiresIn,
  'user': {...userJson, ...filledProfileJson},
};

/// Path of the signed-in user's account and profile.
const mePath = '/api/v1/me';

/// The account of the test user, without the profile.
const userJson = <String, Object?>{
  'id': '01890a5d-ac96-774b-bcce-b302099a8058',
  'email': 'ivanov@edu.hse.ru',
  'first_name': 'Иван',
  'last_name': 'Иванов',
  'account_type': 'student',
  'roles': <Object?>[],
  'name_change_available_at': null,
};

/// Profile fields of a user who has not filled in the profile.
const emptyProfileJson = <String, Object?>{
  'city_id': null,
  'city_timezone': null,
  'dormitory_id': null,
  'faculty_id': null,
  'course': null,
  'profile_complete': false,
};

/// Profile fields of a student of Moscow, living in Dubki.
const filledProfileJson = <String, Object?>{
  'city_id': 'city-moscow',
  'city_timezone': 'Europe/Moscow',
  'dormitory_id': 'dorm-dubki',
  'faculty_id': 'faculty-economics',
  'course': 2,
  'profile_complete': true,
};

/// Current document versions used by registration and consent tests.
const consentDocumentsJson = <Map<String, Object?>>[
  {
    'id': 'community_rules',
    'kind': 'community_rules',
    'version': 1,
    'text': 'Document text',
    'published_at': '2026-11-14T00:00:00Z',
    'required': true,
  },
  {
    'id': 'privacy_policy',
    'kind': 'privacy_policy',
    'version': 1,
    'text': 'Document text',
    'published_at': '2026-11-14T00:00:00Z',
    'required': true,
  },
  {
    'id': 'personal_data_processing',
    'kind': 'personal_data_processing',
    'version': 1,
    'text': 'Document text',
    'published_at': '2026-11-14T00:00:00Z',
    'required': true,
  },
  {
    'id': 'cross_border_transfer',
    'kind': 'cross_border_transfer',
    'version': 1,
    'text': 'Document text',
    'published_at': '2026-11-14T00:00:00Z',
    'required': false,
  },
];
