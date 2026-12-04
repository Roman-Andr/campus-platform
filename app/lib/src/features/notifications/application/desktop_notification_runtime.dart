import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/realtime/personal_wakeups.dart';
import '../../profile/application/my_profile.dart';
import '../../settings/application/settings_controller.dart';
import '../data/desktop_notifications.dart';
import 'push_reference.dart';

final _desktopWakeupsProvider = Provider.autoDispose<PersonalWakeups?>((ref) {
  final status = ref.watch(authStatusProvider.select((value) => value.value));
  final restriction = ref.watch(accountRestrictionProvider);
  final account = ref.watch(
    myProfileProvider.select((value) => value.value?.id),
  );
  if (status != AuthenticationStatus.authenticated ||
      restriction != null ||
      account == null) {
    return null;
  }
  final wakeups = PersonalWakeups(ref);
  ref.onDispose(() => unawaited(wakeups.stop()));
  return wakeups;
});

/// Listens for the server's desktop notification wakeups while Campus runs.
class DesktopNotificationRuntime {
  DesktopNotificationRuntime(
    this._container, [
    DesktopNotifications? notifications,
  ]) : _notifications = notifications ?? DesktopNotifications();

  final ProviderContainer _container;
  final DesktopNotifications _notifications;
  CancelToken _session = CancelToken();
  Future<void> _showing = Future.value();
  int _lastShown = 0;
  bool _signingOut = false;

  AppLocalizations get _strings {
    final locale = _container
        .read(settingsControllerProvider)
        .value
        ?.language
        .locale;
    return lookupAppLocalizations(
      locale ??
          basicLocaleListResolution(
            WidgetsBinding.instance.platformDispatcher.locales,
            AppLocalizations.supportedLocales,
          ),
    );
  }

  Future<void> start() async {
    await _notifications.start(_strings);
    _container.listen(
      settingsControllerProvider.select((value) => value.value?.language),
      (_, _) => unawaited(_notifications.setTrayLanguage(_strings)),
    );
    _container.listen(_desktopWakeupsProvider, (previous, next) {
      _session.cancel();
      _session = CancelToken();
      _lastShown = 0;
      unawaited(_notifications.clear());
      if (next == null) {
        _signingOut = false;
        return;
      }
      final session = _session;
      unawaited(
        next.start(
          reload: () async {},
          onEvent: (event) {
            if (event.data case {'desktop_notification': final Object? data}) {
              final reference = parsePushReference(data);
              if (reference != null) _enqueue(reference, session);
            }
          },
        ),
      );
    }, fireImmediately: true);
  }

  bool _current(CancelToken session) => !session.isCancelled && !_signingOut;

  void _enqueue(PushReference reference, CancelToken session) {
    _showing = _showing.then((_) => _show(reference, session));
    unawaited(_showing);
  }

  Future<void> _show(PushReference reference, CancelToken session) async {
    if (!_current(session) || reference.sequence <= _lastShown) return;
    final api = _container.read(campusApiProvider).notifications;
    final item = await resolvePushReference(api, reference, session);
    if (!_current(session) ||
        item == null ||
        item.read ||
        item.type != 'message.received') {
      return;
    }
    _lastShown = reference.sequence;
    final strings = _strings;
    await _notifications.show(
      id: item.id,
      body: item.text[strings.localeName] ?? strings.pushGenericBody,
      strings: strings,
      open: () {
        if (_current(session)) openPushNotification(_container, item);
      },
    );
    if (!_current(session)) await _notifications.clear();
  }

  Future<void> signingOut() async {
    _signingOut = true;
    _session.cancel();
    await _showing;
    await _notifications.clear();
  }
}
