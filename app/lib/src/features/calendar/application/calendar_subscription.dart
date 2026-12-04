import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/auth/auth_session.dart';

typedef CalendarSubscription = ({String? generation, String? url});

final calendarSubscriptionRepositoryProvider =
    Provider<CalendarSubscriptionRepository>((ref) {
      return CalendarSubscriptionRepository(
        ref.watch(campusApiProvider).calendar,
        ref.watch(secureStorageProvider),
      );
    });

class CalendarSubscriptionRepository {
  CalendarSubscriptionRepository(this._api, this._storage);

  final CalendarClient _api;
  final FlutterSecureStorage _storage;

  String _key(String userId) => 'calendar-feed-$userId';

  Future<CalendarSubscription> read(String userId, CancelToken cancel) async {
    final status = await _api.getCalendarFeed(cancelToken: cancel);
    final generation = status.generation;
    if (generation == null) return (generation: null, url: null);
    String? saved;
    try {
      saved = await _storage.read(key: _key(userId));
    } on PlatformException {
      // The calendar can still be managed when secure storage is unavailable.
    } on UnsupportedError {
      // Some browser contexts do not provide secure storage.
    }
    return (
      generation: generation,
      url: currentCalendarLink(generation, saved),
    );
  }

  Future<CalendarSubscription> rotate(
    String userId,
    String key,
    CancelToken cancel,
  ) async {
    final link = await _api.rotateCalendarFeed(
      cancelToken: cancel,
      options: Options(headers: {idempotencyKeyHeader: key}),
    );
    await _save(userId, '${link.generation}\n${link.url}');
    return (generation: link.generation, url: link.url);
  }

  Future<void> disable(String userId, String key, CancelToken cancel) async {
    await _api.disableCalendarFeed(
      cancelToken: cancel,
      options: Options(headers: {idempotencyKeyHeader: key}),
    );
    await _save(userId, null);
  }

  Future<void> _save(String userId, String? value) async {
    try {
      await _storage.write(key: _key(userId), value: value);
    } on PlatformException {
      // The current link is still available from the rotation response.
    } on UnsupportedError {
      // Some browser contexts do not provide secure storage.
    }
  }
}

String? currentCalendarLink(String generation, String? saved) {
  final prefix = '$generation\n';
  return saved != null && saved.startsWith(prefix)
      ? saved.substring(prefix.length)
      : null;
}
