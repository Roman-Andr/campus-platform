import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/router/app_router.dart';
import '../application/assistant_share.dart';

/// Android receives OS shares while the chat may not be mounted. Only an
/// already-restored private session can take one from the transient inbox.
class AndroidAssistantShare extends ConsumerStatefulWidget {
  const AndroidAssistantShare({
    required this.router,
    required this.child,
    super.key,
  });

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<AndroidAssistantShare> createState() =>
      _AndroidAssistantShareState();
}

class _AndroidAssistantShareState extends ConsumerState<AndroidAssistantShare> {
  static const _channel = MethodChannel('campus/assistant_share');

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<void> _queue = Future<void>.value();
  Object? _boundOwner;
  String? _nonce;

  Object? _activeOwner() =>
      ref.read(authStatusProvider).asData?.value ==
          AuthenticationStatus.authenticated
      ? ref.read(authStorageProvider).current?.sessionIdentity
      : null;

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _schedule();
    });
    ref.listenManual(authStatusProvider, (_, next) {
      if (next.isLoading) return;
      _schedule();
    }, fireImmediately: true);
  }

  void _schedule() {
    if (!mounted || ref.read(authStatusProvider).isLoading) return;
    final observedOwner = _activeOwner();
    // Capture every transition. In particular, a queued logout must never
    // turn into activation for a newer sign-in that already completed.
    _queue = _queue.then((_) => _synchronize(observedOwner));
  }

  Future<void> _synchronize(Object? observedOwner) async {
    if (!mounted) return;
    final owner = identical(observedOwner, _activeOwner())
        ? observedOwner
        : null;
    ref.read(assistantSharedDraftProvider.notifier).discardOther(owner);
    if (!identical(owner, _boundOwner)) {
      _boundOwner = owner;
      _nonce = owner == null ? null : const Uuid().v7();
    }
    final nonce = _nonce;
    try {
      await _channel.invokeMethod<void>('activate', nonce);
      if (!mounted || owner == null || nonce == null) return;
      final text = await _channel.invokeMethod<Object?>('take', nonce);
      if (!mounted || text is! String || !identical(owner, _activeOwner())) {
        return;
      }
      final inbox = ref.read(assistantSharedDraftProvider.notifier);
      if (!inbox.offer(owner, text)) return;
      final router = widget.router;
      final path = router.routerDelegate.currentConfiguration.uri.path;
      if (path != AppRoutes.assistant &&
          !path.startsWith('${AppRoutes.assistant}/')) {
        unawaited(router.push<void>(AppRoutes.assistant));
      }
    } on PlatformException {
      // An unavailable share bridge must not make the regular app unusable.
    } on MissingPluginException {
      // Local desktop and test builds can have no Android bridge.
    }
  }

  @override
  void dispose() {
    if (_supported) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
