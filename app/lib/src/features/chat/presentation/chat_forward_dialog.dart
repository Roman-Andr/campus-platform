import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../data/chat_forward_api.dart';
import 'chat_labels.dart';

Future<bool?> showChatForwardDialog(
  BuildContext context, {
  required ChatForwardSource source,
  required String currentUserId,
  required Object owner,
  required bool Function() sourceIsCurrent,
  required Stream<void> sourceChanges,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  animationStyle: CampusMotion.modalStyle(context),
  builder: (_) => ChatForwardDialog(
    source: source,
    currentUserId: currentUserId,
    owner: owner,
    sourceIsCurrent: sourceIsCurrent,
    sourceChanges: sourceChanges,
  ),
);

/// Proof and delivery IDs are transient. The composer and outbox are unused.
class ChatForwardDialog extends ConsumerStatefulWidget {
  const ChatForwardDialog({
    required this.source,
    required this.currentUserId,
    required this.owner,
    required this.sourceIsCurrent,
    required this.sourceChanges,
    super.key,
  });

  final ChatForwardSource source;
  final String currentUserId;
  final Object owner;
  final bool Function() sourceIsCurrent;
  final Stream<void> sourceChanges;

  @override
  ConsumerState<ChatForwardDialog> createState() => _ChatForwardDialogState();
}

class _ChatForwardDialogState extends ConsumerState<ChatForwardDialog> {
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _sourceChanges;
  final _items = <String, ChatOutput>{};
  final _unavailable = <String>{};
  CancelToken? _request;
  ChatOutput? _destination;
  ForwardPreviewSnapshot? _preview;
  ChatForwardIntent? _intent;
  String? _cursor;
  bool _initial = true;
  bool _loadingFailed = false;
  bool _sending = false;
  bool _ambiguous = false;
  bool _closed = false;
  bool _wasCurrent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _retire();
      },
    );
    _sourceChanges = widget.sourceChanges.listen((_) => _checkSource());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_page());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (_wasCurrent && !current && !_closed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _retire();
      });
    }
    _wasCurrent = current;
  }

  @override
  void dispose() {
    _request?.cancel();
    _lifecycle.dispose();
    unawaited(_sourceChanges.cancel());
    super.dispose();
  }

  bool _scopeCurrent() =>
      mounted &&
      ref.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      identical(
        widget.owner,
        ref.read(authStorageProvider).current?.sessionIdentity,
      ) &&
      !ref.read(chatAccessProvider).containsKey(widget.source.chatId) &&
      widget.sourceIsCurrent();

  bool _canAct() =>
      !_closed &&
      _scopeCurrent() &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  bool _isCurrent(CancelToken request) =>
      identical(_request, request) && !request.isCancelled && _canAct();

  bool _destinationDenied(String id) =>
      ref.read(chatAccessProvider).containsKey(id);

  void _checkSource() {
    if (!_scopeCurrent()) {
      _retire();
    } else if (_destination case final destination?
        when _destinationDenied(destination.id)) {
      if (_sending || _ambiguous) {
        _retire();
      } else if (!_closed) {
        _discardDestination(context.l10n.chatForwardUnavailable);
      }
    }
  }

  void _retire() {
    if (!mounted || _closed) return;
    _request?.cancel();
    setState(() {
      _ambiguous |= _sending;
      _sending = false;
      _request = null;
      _items.clear();
      _unavailable.clear();
      _destination = null;
      _preview = null;
      _intent = null;
      _error = null;
      _closed = true;
    });
  }

  Future<void> _page() async {
    if (!_canAct() || _request != null || (!_initial && _cursor == null)) {
      return;
    }
    final request = CancelToken();
    final cursor = _cursor;
    setState(() {
      _request = request;
      _loadingFailed = false;
    });
    try {
      final page = await ref
          .read(chatForwardApiProvider)
          .destinations(cursor, widget.owner, request);
      if (!_isCurrent(request)) return;
      setState(() {
        for (final chat in page.items) {
          if (chat.id != widget.source.chatId && !_destinationDenied(chat.id)) {
            _items[chat.id] = chat;
          }
        }
        while (_items.length > 100) {
          _items.remove(_items.keys.first);
        }
        _initial = false;
        _cursor = page.nextPage == cursor ? null : page.nextPage;
        _request = null;
      });
    } on Object {
      if (!_isCurrent(request)) return;
      setState(() {
        _request = null;
        _loadingFailed = true;
      });
    }
  }

  Future<void> _choose(ChatOutput destination) async {
    final l10n = context.l10n;
    if (!_canAct() ||
        _sending ||
        _ambiguous ||
        !_items.containsKey(destination.id) ||
        _destinationDenied(destination.id)) {
      return;
    }
    _request?.cancel();
    final request = CancelToken();
    setState(() {
      _request = request;
      _destination = destination;
      _preview = null;
      _intent = null;
      _error = null;
    });
    try {
      final result = await ref
          .read(chatForwardApiProvider)
          .preview(widget.source, destination.id, widget.owner, request);
      if (!_isCurrent(request)) return;
      if (_destinationDenied(destination.id)) {
        _discardDestination(l10n.chatForwardUnavailable);
        return;
      }
      if (!result.expiresAt.isAfter(DateTime.now())) {
        _discardDestination(l10n.chatForwardStale);
        return;
      }
      setState(() {
        _request = null;
        _preview = result;
      });
    } on Object catch (error) {
      if (!_isCurrent(request)) return;
      final status = _errorStatus(error);
      _discardDestination(
        status == 422
            ? l10n.chatForwardUnsupported
            : l10n.chatForwardUnavailable,
        const {403, 404}.contains(status),
      );
    }
  }

  void _discardDestination([String? error, bool unavailable = false]) {
    _request?.cancel();
    setState(() {
      if (unavailable && _destination != null) {
        _unavailable.add(_destination!.id);
      }
      _request = null;
      _destination = null;
      _preview = null;
      _intent = null;
      _error = error;
    });
  }

  Future<void> _confirm() async {
    final l10n = context.l10n;
    final preview = _preview;
    final destination = _destination;
    if (!_canAct() ||
        _request != null ||
        _sending ||
        preview == null ||
        destination == null ||
        _destinationDenied(destination.id)) {
      return;
    }
    if (_intent == null && !preview.expiresAt.isAfter(DateTime.now())) {
      _discardDestination(l10n.chatForwardStale);
      return;
    }
    final intent =
        _intent ??
        (
          destination: destination.id,
          source: widget.source,
          proof: preview.proof,
          clientId: const Uuid().v7(),
          key: const Uuid().v7(),
        );
    final request = CancelToken();
    final wasAmbiguous = _ambiguous;
    setState(() {
      _request = request;
      _sending = true;
      _intent = intent;
      _error = null;
    });
    try {
      await ref
          .read(chatForwardApiProvider)
          .confirm(intent, widget.owner, request);
      if (!_isCurrent(request) || _destinationDenied(destination.id)) return;
      setState(() {
        _request = null;
        _sending = false;
        _ambiguous = false;
        _preview = null;
        _intent = null;
      });
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!_isCurrent(request)) return;
      final status = _errorStatus(error);
      if (status == null ||
          status < 400 ||
          status >= 500 ||
          status == 408 ||
          status == 429) {
        setState(() {
          _request = null;
          _sending = false;
          _ambiguous = wasAmbiguous || status != 429;
          _error = _ambiguous
              ? l10n.chatForwardUncertain
              : l10n.chatFailureRateLimited;
        });
      } else if (wasAmbiguous) {
        _retire();
      } else {
        setState(() => _sending = false);
        _discardDestination(switch (status) {
          409 => l10n.chatForwardStale,
          422 => l10n.chatForwardUnsupported,
          _ => l10n.chatForwardUnavailable,
        }, const {403, 404}.contains(status));
      }
    }
  }

  static int? _errorStatus(Object error) => switch (error) {
    DioException(:final response) => response?.statusCode,
    ProblemFailure(:final status) => status,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(authStatusProvider, (_, _) => _checkSource())
      ..listen(chatAccessProvider, (_, _) => _checkSource());
    final l10n = context.l10n;
    final destination = _destination;
    final preview = _preview;
    final showDetails = !_closed && _scopeCurrent();
    final denied = ref.watch(chatAccessProvider);
    final visible = showDetails
        ? _items.values.where(
            (chat) =>
                !_unavailable.contains(chat.id) && !denied.containsKey(chat.id),
          )
        : const <ChatOutput>[];
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        scrollable: true,
        title: Text(l10n.chatForwardTitle),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!showDetails)
                Text(
                  _ambiguous
                      ? l10n.chatForwardUncertain
                      : l10n.chatForwardUnavailable,
                )
              else if (destination == null) ...[
                if (!_initial && visible.isEmpty && _request == null)
                  Text(l10n.chatForwardEmpty),
                for (final chat in visible)
                  ListTile(
                    key: ValueKey('chat-forward-to-${chat.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      chatDisplayName(l10n, chat, widget.currentUserId),
                    ),
                    onTap: _request == null ? () => _choose(chat) : null,
                  ),
                if (_request == null && (_cursor != null || _loadingFailed))
                  TextButton(
                    onPressed: _page,
                    child: Text(
                      _loadingFailed
                          ? l10n.errorRetry
                          : l10n.chatSearchLoadMore,
                    ),
                  ),
              ] else ...[
                Text(chatDisplayName(l10n, destination, widget.currentUserId)),
                if (preview != null) ...[
                  const SizedBox(height: CampusSpace.sm),
                  SelectableText(
                    preview.text,
                    key: const Key('chat-forward-text'),
                  ),
                ],
              ],
              if (showDetails && _request != null)
                const LinearProgressIndicator(),
              if (showDetails && _error != null)
                Text(_error!, key: const Key('chat-forward-error')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            child: Text(l10n.chatSharedClose),
          ),
          if (showDetails && destination != null && !_ambiguous)
            TextButton(
              onPressed: _sending ? null : _discardDestination,
              child: Text(l10n.chatForwardChange),
            ),
          if (showDetails && preview != null)
            FilledButton(
              key: const Key('chat-forward-confirm'),
              onPressed: _request == null ? _confirm : null,
              child: Text(
                _intent == null ? l10n.chatForwardAction : l10n.errorRetry,
              ),
            ),
        ],
      ),
    );
  }
}
