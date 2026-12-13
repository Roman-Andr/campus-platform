import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../data/chat_pins_api.dart';

class ChatPinsDialog extends ConsumerStatefulWidget {
  const ChatPinsDialog({
    required this.chatId,
    required this.owner,
    required this.source,
    required this.contentChanges,
    required this.onAccessFailure,
    super.key,
  });

  final String chatId;
  final Object owner;
  final CancelToken source;
  final Stream<void> contentChanges;
  final ValueChanged<Object> onAccessFailure;

  @override
  ConsumerState<ChatPinsDialog> createState() => _ChatPinsDialogState();
}

class _ChatPinsDialogState extends ConsumerState<ChatPinsDialog> {
  CancelToken? _request;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  List<ChatPin>? _pins;
  bool _failed = false;
  bool _foreground = true;
  bool _initial = false;

  bool get _current =>
      mounted &&
      !widget.source.isCancelled &&
      _foreground &&
      !ref.read(chatAccessProvider).containsKey(widget.chatId) &&
      ref.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      identical(
        widget.owner,
        ref.read(authStorageProvider).current?.sessionIdentity,
      );

  @override
  void initState() {
    super.initState();
    _changes = widget.contentChanges.listen((_) => unawaited(_refresh()));
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        unawaited(_refresh());
      },
    );
    ref.listenManual(authStatusProvider, (_, _) {
      if (!_current) unawaited(_refresh());
    });
    ref.listenManual(chatAccessProvider, (_, _) {
      if (!_current) unawaited(_refresh());
    });
    unawaited(
      widget.source.whenCancel.then((_) {
        if (mounted) unawaited(_refresh());
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initial && ModalRoute.isCurrentOf(context) == true) {
      _initial = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refresh());
      });
    }
  }

  Future<void> _refresh() async {
    _request?.cancel();
    final cancel = _request = CancelToken();
    final canRead = _current && ref.read(networkStatusProvider);
    setState(() {
      _pins = null;
      _failed = !canRead;
    });
    if (!canRead) return;
    try {
      final snapshot = await ref
          .read(chatPinsApiProvider)
          .list(widget.chatId, widget.owner, cancel);
      if (!mounted ||
          !_current ||
          cancel.isCancelled ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      setState(() => _pins = snapshot.items);
    } on Object catch (error) {
      if (_current && !cancel.isCancelled) {
        widget.onAccessFailure(error);
        setState(() => _failed = true);
      }
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _lifecycle.dispose();
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pins = _current ? _pins : null;
    return AlertDialog(
      title: Text(l10n.chatPinsTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_current || _failed)
            Text(l10n.chatPinsUnavailable)
          else if (pins == null)
            const LinearProgressIndicator()
          else if (pins.isEmpty)
            Text(l10n.chatPinsEmpty)
          else
            for (final pin in pins)
              ListTile(
                key: ValueKey('chat-pin-${pin.messageId}'),
                title: Text(l10n.chatPinnedMessage(pin.sequence)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  if (_current &&
                      ModalRoute.isCurrentOf(context) == true &&
                      (_pins?.contains(pin) ?? false)) {
                    Navigator.of(context).pop(pin);
                  }
                },
              ),
        ],
      ),
      actions: [
        if (_current && _failed)
          TextButton(onPressed: _refresh, child: Text(l10n.errorRetry)),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}
