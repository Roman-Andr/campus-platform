import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_upload.dart';
import '../../../core/router/app_router.dart';
import '../application/assistant_share.dart';
import '../application/assistant_share_document.dart';
import '../application/assistant_share_image.dart';
import '../application/assistant_share_wait.dart';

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
  AppLifecycleListener? _lifecycle;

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
      if (call.method == 'documentExpired' && call.arguments is String) {
        ref
            .read(assistantSharedDraftProvider.notifier)
            .discardDocument(_boundOwner, id: call.arguments as String);
      }
    });
    _lifecycle = AppLifecycleListener(
      onInactive: () => ref
          .read(assistantSharedDraftProvider.notifier)
          .discardDocument(_boundOwner),
    );
    ref.listenManual(authStatusProvider, (_, next) {
      if (next.isLoading) return;
      final nonce = _nonce;
      final owner = _activeOwner();
      if (!identical(owner, _boundOwner) && nonce != null) {
        ref.read(assistantSharedDraftProvider.notifier).discardOther(owner);
        // Cancel a provider read without waiting for the serialized take call.
        _channel.invokeMethod<void>('invalidate', nonce).ignore();
      }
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
      final maxPhotoBytes = ref.read(photoConfigProvider).maxBytes;
      final payload = await awaitAssistantShareRead(
        _channel.invokeMethod<Object?>('take', {
          'owner': nonce,
          'maxPhotoBytes': maxPhotoBytes,
        }),
      );
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          !identical(owner, _activeOwner())) {
        return;
      }
      final inbox = ref.read(assistantSharedDraftProvider.notifier);
      bool current() =>
          mounted &&
          identical(owner, _activeOwner()) &&
          _nonce == nonce &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      final document = AssistantSharedDocumentOffer.parse(
        payload,
        read: (id) async {
          if (!current()) return null;
          final args = {
            'owner': nonce,
            'documentOffer': id,
            'maxBytes': assistantSharedDocumentMaxBytes,
          };
          try {
            final value = await awaitAssistantShareRead(
              _channel.invokeMethod<Object?>('readDocument', args),
            );
            if (!current() || value == null) {
              await _discardDocument(nonce, id);
              return null;
            }
            return value;
          } on PlatformException catch (error) {
            if (error.code == 'assistant_share_busy') {
              await _discardDocument(nonce, id);
            }
            return null;
          } on MissingPluginException {
            return null;
          }
        },
        discard: (id) => _discardDocument(nonce, id),
      );
      final offered = switch (payload) {
        final String text => inbox.offer(owner, text),
        _ when document != null => inbox.offerDocument(owner, document),
        _ => switch (AssistantSharedImage.read(payload, maxPhotoBytes)) {
          final image? => inbox.offerPhoto(owner, image),
          null => false,
        },
      };
      if (!offered) {
        if (document != null) unawaited(document.discard());
        return;
      }
      final router = widget.router;
      final matches = router.routerDelegate.currentConfiguration;
      final last = matches.isNotEmpty ? matches.last : null;
      // Imperative pushes leave the underlying configuration URI unchanged.
      // Do not replace an already visible assistant or reset its current draft.
      final path = last is ImperativeRouteMatch
          ? last.matches.uri.path
          : matches.uri.path;
      if (path != AppRoutes.assistant &&
          (path != AppRoutes.temporaryAssistant || document != null)) {
        unawaited(router.push<void>(AppRoutes.assistant));
      }
    } on PlatformException catch (error) {
      // An unavailable share bridge must not make the regular app unusable.
      if ((error.code == 'assistant_share_busy' ||
              error.code == 'assistant_share_timeout') &&
          mounted &&
          identical(owner, _activeOwner()) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.assistantSharePhotoBusy)),
        );
      }
    } on MissingPluginException {
      // Local desktop and test builds can have no Android bridge.
    }
  }

  Future<void> _discardDocument(String nonce, String id) async {
    try {
      await _channel
          .invokeMethod<void>('discardDocument', {
            'owner': nonce,
            'documentOffer': id,
          })
          .timeout(const Duration(seconds: 1));
    } on PlatformException {
      // The grant may already have expired or been discarded on Android.
    } on MissingPluginException {
      // The platform bridge is optional.
    } on TimeoutException {
      // Native lifecycle and TTL guards still discard an unresponsive offer.
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    if (_supported) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
