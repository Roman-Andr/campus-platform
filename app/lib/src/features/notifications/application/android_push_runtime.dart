import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/notification_route.dart';
import '../../profile/application/my_profile.dart';
import '../../settings/application/settings_controller.dart';
import '../data/android_push.dart';
import 'notifications.dart';

bool get supportsAndroidPush =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Keeps the platform binding in step with the current Campus session.
class AndroidPushRuntime with WidgetsBindingObserver {
  AndroidPushRuntime(this._container, [this._platform = const AndroidPush()]);

  final ProviderContainer _container;
  final AndroidPush _platform;
  final _subscriptions = <ProviderSubscription<Object?>>[];
  bool _disposed = false;
  MutationKeys _registrations = MutationKeys();
  MutationKeys _removals = MutationKeys();
  CancelToken _requests = CancelToken();
  String? _registeredToken;
  String? _registeredAccount;
  bool _unregistered = false;
  bool _signingOut = false;
  bool? _available;
  bool _syncing = false;
  bool _syncRequested = false;
  bool _opening = false;
  bool _openRequested = false;

  bool get _signedIn =>
      !_disposed &&
      !_signingOut &&
      _container.read(accountRestrictionProvider) == null &&
      _container.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated;

  NotificationsClient get _api =>
      _container.read(campusApiProvider).notifications;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _platform.listen(
      changed: _wake,
      received: () {
        if (_signedIn) {
          unawaited(_container.read(notificationsFeedProvider.notifier).sync());
        }
      },
    );
    _subscriptions.addAll([
      _container.listen<AsyncValue<AuthenticationStatus>>(authStatusProvider, (
        _,
        next,
      ) {
        if (next.value == AuthenticationStatus.unauthenticated) {
          _signingOut = false;
          _resetRequests();
          unawaited(_clearPlatform());
        } else {
          _wake();
        }
      }),
      _container.listen<bool>(
        accountRestrictionProvider.select((value) => value != null),
        (_, blocked) {
          if (blocked) {
            _resetRequests();
            unawaited(_clearPlatform());
          } else {
            _wake();
          }
        },
      ),
      _container.listen(myProfileProvider, (_, _) => _wake()),
      _container.listen(
        settingsControllerProvider.select(
          (settings) => settings.value?.language,
        ),
        (_, _) => _wake(),
      ),
      _container.listen<AsyncValue<bool>>(networkAvailabilityProvider, (
        _,
        next,
      ) {
        if (next.value == true) _wake();
      }),
    ]);
    if (_signedIn) {
      _wake();
    } else {
      unawaited(_clearPlatform());
    }
  }

  void dispose() {
    _disposed = true;
    _requests.cancel();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    WidgetsBinding.instance.removeObserver(this);
    _platform.stopListening();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _wake();
  }

  Future<void> signingOut() async {
    _signingOut = true;
    _resetRequests();
    await _clearPlatform();
    if (_available != true ||
        _container.read(accountRestrictionProvider) != null) {
      return;
    }
    try {
      await _unregister(_requests);
    } on DioException {
      // Sign-out also revokes the session if the server can be reached.
    }
  }

  void _resetRequests() {
    _requests.cancel();
    _requests = CancelToken();
    _registrations = MutationKeys();
    _removals = MutationKeys();
    _registeredToken = null;
    _registeredAccount = null;
    _unregistered = false;
  }

  Future<void> _clearPlatform() async {
    try {
      await _platform.clear();
    } on PlatformException {
      // Keep the app usable if Android cannot update its push state.
    } on MissingPluginException {
      // This engine has no Android push bridge.
    }
  }

  void _wake() {
    if (!_signedIn) return;
    unawaited(_sync());
    if (_container.read(myProfileProvider).asData?.value?.profileComplete ==
        true) {
      unawaited(_open());
    }
  }

  Future<void> _sync() async {
    _syncRequested = true;
    if (_syncing) return;
    _syncing = true;
    try {
      while (_syncRequested && _signedIn) {
        _syncRequested = false;
        try {
          await _reconcile(_requests);
        } on DioException {
          // A connectivity change or the next resume retries the same intent.
        } on PlatformException {
          // An unavailable push provider does not affect the inbox.
        } on MissingPluginException {
          _available = false;
        }
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _reconcile(CancelToken requests) async {
    if (!(_available ??= await _platform.available()) || !_current(requests)) {
      return;
    }

    final profile = _container.read(myProfileProvider).asData?.value;
    final account = profile?.id ?? _registeredAccount;
    if (account == null) return;
    final allowed = await _platform.permission();
    if (!_current(requests)) return;
    if (!allowed) {
      await _clearPlatform();
      if (_current(requests) && !_unregistered) await _unregister(requests);
      return;
    }

    final token = await _platform.token();
    if (token == null || !_current(requests)) return;
    if (token != _registeredToken || account != _registeredAccount) {
      await _register(account, token, requests);
    }
    if (!_current(requests)) return;
    await _platform.activate(
      account: account,
      token: token,
      copy: _localizedCopy(),
      allowText: profile?.crossBorderTransferAllowed ?? false,
    );
  }

  bool _current(CancelToken requests) => !requests.isCancelled && _signedIn;

  Future<void> _register(
    String account,
    String token,
    CancelToken requests,
  ) async {
    final keys = _registrations;
    final intent = '$account:$token';
    await _api.registerPushToken(
      body: PushTokenInput(token: token),
      cancelToken: requests,
      options: Options(headers: {idempotencyKeyHeader: keys.of(intent)}),
    );
    keys.done(intent);
    if (!_current(requests)) return;
    _registeredAccount = account;
    _registeredToken = token;
    _unregistered = false;
  }

  Future<void> _unregister(CancelToken requests) async {
    final keys = _removals;
    const intent = 'unregister';
    await _api.unregisterPushToken(
      cancelToken: requests,
      options: Options(headers: {idempotencyKeyHeader: keys.of(intent)}),
    );
    keys.done(intent);
    if (requests.isCancelled) return;
    _registeredToken = null;
    _unregistered = true;
  }

  Map<String, String> _localizedCopy() {
    final language = _container
        .read(settingsControllerProvider)
        .value
        ?.language
        .locale;
    return {
      'language': language?.languageCode ?? '',
      for (final locale in AppLocalizations.supportedLocales)
        ..._copyFor(locale),
    };
  }

  Map<String, String> _copyFor(Locale locale) {
    final strings = lookupAppLocalizations(locale);
    final code = locale.languageCode;
    return {
      'title_$code': strings.appTitle,
      'channel_$code': strings.notificationsTitle,
      'body_$code': strings.pushGenericBody,
    };
  }

  Future<void> _open() async {
    _openRequested = true;
    if (_opening) return;
    _opening = true;
    try {
      while (_openRequested && _signedIn) {
        _openRequested = false;
        final requests = _requests;
        try {
          final target = await _platform.takeOpen();
          if (target != null && _current(requests)) {
            await _openReference(target, requests);
          }
        } on PlatformException {
          // The inbox remains available through the normal navigation.
        } on MissingPluginException {
          return;
        }
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _openReference(
    AndroidPushReference target,
    CancelToken requests,
  ) async {
    NotificationOutput? item;
    try {
      final page = await _api.notificationFeed(
        afterSequence: target.sequence - 1,
        ascending: true,
        size: 1,
        cancelToken: requests,
      );
      final first = page.items.firstOrNull;
      if (first?.id == target.id && first?.sequence == target.sequence) {
        item = first;
      }
    } on DioException {
      // Open the inbox, whose normal error state offers a retry.
    }
    if (!_current(requests)) return;
    final route = item == null
        ? null
        : notificationRoute(item.type, item.params);
    if (route != null && item != null && !item.read) {
      unawaited(
        _container
            .read(notificationsFeedProvider.notifier)
            .markRead(item)
            .onError<DioException>((_, _) {}),
      );
    }
    final router = _container.read(appRouterProvider);
    final destination = route ?? AppRoutes.notifications;
    if (router.state.uri.toString() != destination) {
      unawaited(router.push(destination));
    }
  }
}
