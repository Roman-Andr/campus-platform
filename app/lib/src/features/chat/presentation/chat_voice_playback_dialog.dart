import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../application/chat_history.dart';
import '../application/voice_playback_controller.dart';
import '../data/chat_voice_android_player.dart';
import '../data/chat_voice_feed.dart';
import '../data/chat_voice_wire_client.dart';
import '../domain/chat.dart';

/// The root dialog is the only allowed playback scope. Audio stops when it is
/// covered, the app is paused, or the message disappears from current history.
class ChatVoicePlaybackDialog extends ConsumerStatefulWidget {
  const ChatVoicePlaybackDialog({
    required this.owner,
    required this.source,
    required this.isChatCurrent,
    super.key,
  });

  final Object owner;
  final ChatVoiceReadSource source;
  final bool Function() isChatCurrent;

  @override
  ConsumerState<ChatVoicePlaybackDialog> createState() =>
      _ChatVoicePlaybackDialogState();
}

class _ChatVoicePlaybackDialogState
    extends ConsumerState<ChatVoicePlaybackDialog> {
  final _platformScope = const Uuid().v7();
  late final VoicePlaybackController _playback;
  late final VoicePlaybackScope _scope;
  late final VoiceParent _parent;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<Object?> _sessionIdentity;
  late final StreamSubscription<VoicePlaybackState> _states;
  ModalRoute<dynamic>? _route;
  bool _retired = false;
  int _position = 0;

  bool get _isVisible =>
      mounted &&
      !_retired &&
      _route?.isCurrent == true &&
      widget.isChatCurrent();

  @override
  void initState() {
    super.initState();
    final source = widget.source;
    _scope = VoicePlaybackScope(account: widget.owner, chatId: source.chatId);
    _parent = (
      chatId: source.chatId,
      messageId: source.messageId,
      attachmentId: source.voiceId,
    );
    final android = ref.read(chatVoiceAndroidPlayerProvider);
    _playback =
        VoicePlaybackController(
            canRead: (scope, parent) => _resolve(scope, parent) != null,
            fetch: createChatVoiceFeedFetcher(
              wire: ref.read(chatVoiceWireClientProvider),
              resolve: _resolve,
              openPaused: (wave, frames, cancel) => android.open(
                scope: _platformScope,
                frames: frames,
                wave: wave,
                isCurrent: () =>
                    !cancel.revoked && _resolve(_scope, _parent) != null,
                whenRevoked: cancel.whenRevoked,
              ),
            ),
          )
          ..bind(_scope)
          ..setForeground(true);
    _states = _playback.states.listen((state) {
      if (!mounted) return;
      setState(() {
        if (state == VoicePlaybackState.ended ||
            state == VoicePlaybackState.loading) {
          _position = 0;
        }
      });
    });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) {
          _retire();
          if (mounted) setState(() {});
        }
      },
    );
    ref.listenManual(chatHistoryProvider(source.chatId), (_, _) => _recheck());
    ref.listenManual(chatAccessProvider, (_, _) => _recheck());
    _sessionIdentity = ref
        .read(authStorageProvider)
        .sessionIdentityChanges
        .listen((owner) {
          if (mounted && !identical(owner, widget.owner)) _recheck();
        });
    ref.listenManual(authStatusProvider, (_, _) => _recheck());
    ref.listenManual(networkStatusProvider, (_, _) => _recheck());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (ModalRoute.isCurrentOf(context) == false) _retire();
  }

  ChatVoiceReadSource? _resolve(VoicePlaybackScope scope, VoiceParent parent) {
    if (!_isVisible ||
        !identical(scope, _scope) ||
        parent != _parent ||
        ref.read(authStatusProvider).value !=
            AuthenticationStatus.authenticated ||
        !identical(
          ref.read(authStorageProvider).current?.sessionIdentity,
          widget.owner,
        ) ||
        ref.read(chatAccessProvider).containsKey(scope.chatId) ||
        !ref.read(networkStatusProvider)) {
      return null;
    }
    final message = ref
        .read(chatHistoryProvider(scope.chatId))
        .value
        ?.messages
        .where(
          (message) =>
              message.chatId == scope.chatId && message.id == parent.messageId,
        )
        .firstOrNull;
    final voice = message == null ? null : chatVoiceOf(message);
    if (voice?.id != parent.attachmentId ||
        voice?.frameCount != widget.source.frameCount) {
      return null;
    }
    return widget.source;
  }

  void _recheck() {
    if (!mounted) return;
    _playback.recheckAccess();
    if (_resolve(_scope, _parent) == null) {
      _retire();
      setState(() {});
    }
  }

  void _retire() {
    if (_retired) return;
    _retired = true;
    _playback.setForeground(false);
    _playback.bind(null);
  }

  Future<void> _seek(double frame) async {
    final target = frame.round();
    final moved = await _playback.seekSample(_scope, _parent, target);
    if (moved && _resolve(_scope, _parent) != null) {
      setState(() => _position = target);
    }
  }

  @override
  void dispose() {
    _retire();
    _lifecycle.dispose();
    unawaited(_sessionIdentity.cancel());
    unawaited(_states.cancel());
    unawaited(_playback.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = _playback.state;
    final active = _resolve(_scope, _parent) != null;
    final playing = state == VoicePlaybackState.playing;
    final loading = state == VoicePlaybackState.loading;
    final seeking =
        state == VoicePlaybackState.paused || state == VoicePlaybackState.ended;
    final max = (widget.source.frameCount - 1).toDouble();
    return AlertDialog(
      title: Text(l.chatVoicePlay),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!active || state == VoicePlaybackState.unavailable)
            Text(l.chatVoiceUnavailable),
          if (active && loading) const LinearProgressIndicator(),
          if (active && max > 0)
            Semantics(
              label: l.chatVoicePosition,
              child: Slider(
                value: _position.clamp(0, max).toDouble(),
                max: max,
                onChanged: seeking ? _seek : null,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: active && !loading
              ? () => unawaited(
                  playing
                      ? _playback.pause(_scope, _parent)
                      : _playback.play(_scope, _parent),
                )
              : null,
          child: Text(playing ? l.chatVoicePause : l.chatVoicePlay),
        ),
      ],
    );
  }
}
