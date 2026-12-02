import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/auth/auth_session.dart';
import 'notifications.dart' show notificationsRetry;

final notificationSettingsProvider =
    AsyncNotifierProvider.autoDispose<
      NotificationSettingsController,
      NotificationSettingsSnapshot
    >(NotificationSettingsController.new, retry: notificationsRetry);

typedef NotificationSettingsSnapshot = ({
  NotificationSettingsOutput settings,
  bool busy,
});

/// The server snapshot shared by notification preferences and chat mute.
class NotificationSettingsController
    extends AsyncNotifier<NotificationSettingsSnapshot> {
  late MutationKeys _keys;
  late CancelToken _cancel;

  @override
  Future<NotificationSettingsSnapshot> build() async {
    final status = ref.watch(authStatusProvider.select((value) => value.value));
    final api = ref.watch(campusApiProvider).notifications;
    final cancel = _cancel = CancelToken();
    _keys = MutationKeys();
    ref.onDispose(cancel.cancel);
    if (status != AuthenticationStatus.authenticated) {
      throw const CancelledFailure();
    }
    return _read(api, cancel);
  }

  Future<NotificationSettingsSnapshot> _read(
    NotificationsClient api,
    CancelToken cancel,
  ) async =>
      (settings: await api.readSettings(cancelToken: cancel), busy: false);

  Future<void> reload() async {
    final snapshot = state.value;
    if (state.isLoading || snapshot?.busy == true) return;
    final api = ref.read(campusApiProvider).notifications;
    final cancel = _cancel;
    state = snapshot == null
        ? const AsyncLoading()
        : AsyncData((settings: snapshot.settings, busy: true));
    final result = await AsyncValue.guard(() => _read(api, cancel));
    if (!cancel.isCancelled) state = result;
  }

  Future<void> save(NotificationSettingsPatch patch) async {
    final snapshot = state.value;
    if (state.isLoading ||
        snapshot == null ||
        snapshot.busy ||
        snapshot.settings.version != patch.version) {
      throw StateError('The settings snapshot changed before saving.');
    }

    final keepAlive = ref.keepAlive();
    final api = ref.read(campusApiProvider).notifications;
    final cancel = _cancel;
    final keys = _keys;
    final intent = jsonEncode(patch.toJson());
    final key = keys.of(intent);
    state = AsyncData((settings: snapshot.settings, busy: true));
    try {
      final saved = await api.updateSettings(
        body: patch,
        cancelToken: cancel,
        options: Options(headers: {idempotencyKeyHeader: key}),
      );
      if (cancel.isCancelled) throw const CancelledFailure();
      keys.done(intent);
      state = AsyncData((settings: saved, busy: false));
    } on Object catch (error) {
      if (cancel.isCancelled) rethrow;
      if (ApiFailure.from(error) case ProblemFailure(
        code: ProblemCode.notificationSettingsVersionConflict,
      )) {
        keys.done(intent);
        // A stale mute list must never be retried against a new version.
        final current = await AsyncValue.guard(() => _read(api, cancel));
        if (!cancel.isCancelled) state = current;
      } else {
        state = AsyncData(snapshot);
      }
      rethrow;
    } finally {
      keepAlive.close();
    }
  }
}
