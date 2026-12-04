import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../profile/application/my_profile.dart';
import '../data/web_push_platform.dart';
import 'push_reference.dart';

final webPushRuntimeProvider = Provider<WebPushRuntime?>((ref) => null);

enum WebPushStatus { loading, unavailable, off, blocked, on, failed }

class WebPushRuntime extends ValueNotifier<WebPushStatus>
    with WidgetsBindingObserver {
  WebPushRuntime(this._container) : super(WebPushStatus.loading);

  final ProviderContainer _container;
  CancelToken _session = CancelToken();
  String? _key;
  Future<void>? _pending;
  bool _signingOut = false;

  NotificationsClient get _api =>
      _container.read(campusApiProvider).notifications;

  bool get _signedIn =>
      !_signingOut &&
      _container.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      _container.read(accountRestrictionProvider) == null;

  bool _current(CancelToken session) => !session.isCancelled && _signedIn;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    listenForBrowserPushClicks(_open);
    _container.listen(authStatusProvider, (_, status) {
      if (status.value == AuthenticationStatus.unauthenticated) {
        _reset();
        unawaited(_clearBrowser());
      } else {
        _refresh();
        _open();
      }
    });
    _container.listen(accountRestrictionProvider, (previous, restriction) {
      if (restriction != null) {
        _reset();
        unawaited(_clearBrowser());
      } else if (previous != null) {
        _refresh();
        _open();
      }
    });
    _container.listen(myProfileProvider, (_, _) => _open());
    _refresh();
    _open();
  }

  void _reset() {
    _session.cancel();
    _session = CancelToken();
    _key = null;
    _signingOut = false;
    value = WebPushStatus.loading;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
      _open();
    }
  }

  void _refresh() {
    if (_signedIn) _run(_reconcile);
  }

  Future<void> _reconcile(CancelToken session) async {
    final key = (await _api.readWebPushConfig(cancelToken: session)).publicKey;
    if (!_current(session)) return;
    _key = key;
    if (key == null) {
      value = WebPushStatus.unavailable;
      return;
    }
    final subscription = await prepareBrowserPush(key);
    if (!_current(session)) return;
    if (subscription == null) {
      await _api.unregisterWebPush(cancelToken: session);
      if (_current(session)) _setInactive();
    } else {
      await _register(subscription, session);
    }
  }

  void retry() => _refresh();

  void enable() {
    final key = _key;
    if (key == null) {
      _refresh();
      return;
    }
    _run((session) async {
      final subscription = await enableBrowserPush(key);
      if (!_current(session)) return;
      if (subscription == null) {
        _setInactive();
      } else {
        await _register(subscription, session);
      }
    });
  }

  void disable() => _run((session) async {
    await disableBrowserPush();
    if (!_current(session)) return;
    await _api.unregisterWebPush(cancelToken: session);
    if (_current(session)) _setInactive();
  });

  void _run(Future<void> Function(CancelToken) action) {
    if (!_signedIn || _pending != null) return;
    final session = _session;
    value = WebPushStatus.loading;
    _pending = _runAction(action, session).whenComplete(() {
      _pending = null;
      if (session.isCancelled && _signedIn) _refresh();
    });
    unawaited(_pending);
  }

  Future<void> _runAction(
    Future<void> Function(CancelToken) action,
    CancelToken session,
  ) async {
    try {
      await action(session);
    } on Object {
      if (_current(session)) value = WebPushStatus.failed;
    }
  }

  void _setInactive() {
    value = browserPushPermission() == 'denied'
        ? WebPushStatus.blocked
        : WebPushStatus.off;
  }

  Future<void> _register(String raw, CancelToken session) async {
    final subscription = WebPushSubscriptionInput.fromJson(
      jsonDecode(raw) as Map<String, Object?>,
    );
    await _api.registerWebPush(body: subscription, cancelToken: session);
    if (_current(session)) value = WebPushStatus.on;
  }

  Future<void> _clearBrowser() async {
    try {
      await disableBrowserPush();
    } on Object {
      // Session revocation still prevents any future server delivery.
    }
  }

  Future<void> signingOut() async {
    _signingOut = true;
    _session.cancel();
    await _pending;
    await _clearBrowser();
    if (_container.read(accountRestrictionProvider) != null) return;
    try {
      await _api.unregisterWebPush();
    } on DioException {
      // The normal sign-out request also revokes the session.
    }
  }

  void _open() {
    if (!_signedIn ||
        _container.read(myProfileProvider).value?.profileComplete != true) {
      return;
    }
    final pending = takeBrowserPushClick();
    if (pending == null) return;
    final PushReference? target;
    try {
      target = parsePushReference(jsonDecode(pending));
    } on FormatException {
      return;
    }
    final reference = target;
    if (reference == null) return;
    final session = _session;
    unawaited(() async {
      final item = await resolvePushReference(_api, reference, session);
      if (_current(session)) openPushNotification(_container, item);
    }());
  }
}
