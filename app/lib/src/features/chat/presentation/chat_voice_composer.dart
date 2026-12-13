import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../application/chat_voice_delivery.dart';
import '../application/voice_playback_controller.dart';
import '../data/chat_voice_android_player.dart';
import '../data/chat_voice_capture.dart';
import '../data/chat_voice_wire_client.dart';
import 'voice_draft_controls.dart';

/// A voice-only sheet on the root navigator. Text/photo drafts stay untouched.
class ChatVoiceComposer extends ConsumerStatefulWidget {
  const ChatVoiceComposer({
    required this.chat,
    required this.owner,
    required this.sender,
    super.key,
  });

  final String chat;
  final Object owner;
  final String sender;

  @override
  ConsumerState<ChatVoiceComposer> createState() => _ChatVoiceComposerState();
}

class _ChatVoiceComposerState extends ConsumerState<ChatVoiceComposer> {
  final _scope = const Uuid().v7();
  final _recording = Stopwatch();
  late final ChatVoiceCapture _capture;
  late final ChatVoiceAndroidPlayer _speaker;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<Object?> _sessionIdentity;
  late final StreamSubscription<ChatVoiceCaptureSignal> _signals;
  ModalRoute<dynamic>? _route;
  var _foreground = true;
  var _retired = false;
  var _activated = false;
  var _permission = false;
  var _capturePhase = VoiceDraftPhase.idle;
  int? _captureId;
  ChatVoiceCaptureSignal? _earlySignal;
  Timer? _clock;
  Uint8List? _pcm;
  VoicePlaybackPlayer? _preview;
  VoicePlaybackCancellation? _previewCancel;
  // Managed with the corresponding decoder lease in _closePreview.
  // ignore: cancel_subscriptions
  StreamSubscription<Object>? _previewEnded;
  Object? _playEpisode;
  var _needsRestart = false;
  int _position = 0;
  ChatVoiceDelivery? _delivery;
  var _previewBusy = false;
  var _sending = false;
  double? _sendProgress;
  var _sendFailed = false;

  bool get _current =>
      mounted &&
      !_retired &&
      _foreground &&
      _route?.isCurrent == true &&
      ref.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      identical(
        ref.read(authStorageProvider).current?.sessionIdentity,
        widget.owner,
      ) &&
      !ref.read(chatAccessProvider).containsKey(widget.chat);

  @override
  void initState() {
    super.initState();
    _capture = ref.read(chatVoiceCaptureProvider);
    _speaker = ref.read(chatVoiceAndroidPlayerProvider);
    _signals = _capture.events.listen(_onCaptureSignal);
    _sessionIdentity = ref
        .read(authStorageProvider)
        .sessionIdentityChanges
        .listen((owner) {
          if (mounted && !identical(owner, widget.owner)) {
            _invalidate();
            setState(() {});
          }
        });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final active = state == AppLifecycleState.resumed;
        if (_foreground == active) return;
        _foreground = active;
        if (!active && _capturePhase != VoiceDraftPhase.requestingPermission) {
          _invalidate();
        }
        // A permission reply can arrive before Android resumes the Activity.
        if (mounted) setState(() {});
      },
    );
    ref.listenManual(authStatusProvider, (_, next) {
      if (next.value == AuthenticationStatus.unauthenticated ||
          !identical(
            ref.read(authStorageProvider).current?.sessionIdentity,
            widget.owner,
          )) {
        _invalidate();
        if (mounted) setState(() {});
      }
    });
    ref.listenManual(chatAccessProvider, (_, denied) {
      if (denied.containsKey(widget.chat)) {
        _invalidate();
        if (mounted) setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current) unawaited(_activate());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (ModalRoute.isCurrentOf(context) == false) _invalidate();
  }

  @override
  void dispose() {
    _invalidate();
    _lifecycle.dispose();
    unawaited(_sessionIdentity.cancel());
    unawaited(_signals.cancel());
    super.dispose();
  }

  Future<void> _activate() async {
    try {
      await _capture.activate(_scope);
      if (!_current) return;
      final permission = await _capture.hasPermission(_scope);
      if (_current) {
        setState(() {
          _activated = true;
          _permission = permission;
        });
      }
    } on Object {
      _failure();
    }
  }

  Future<void> _requestPermission() async {
    if (!_current || !_activated || _capturePhase != VoiceDraftPhase.idle) {
      return;
    }
    setState(() => _capturePhase = VoiceDraftPhase.requestingPermission);
    try {
      final granted = await _capture.requestPermission(_scope);
      // Android permission UI can transiently hide the Activity. This
      // callback only updates the affordance; it never starts the recorder.
      if (!mounted || _retired || _route?.isCurrent != true) return;
      setState(() {
        _permission = granted;
        _capturePhase = VoiceDraftPhase.idle;
      });
    } on Object {
      _failure();
    }
  }

  Future<void> _start() async {
    if (!_current ||
        !_activated ||
        !_permission ||
        _capturePhase != VoiceDraftPhase.idle) {
      return;
    }
    setState(() => _capturePhase = VoiceDraftPhase.starting);
    try {
      final id = await _capture.start(_scope);
      if (!_current) return;
      setState(() {
        _captureId = id;
        _capturePhase = VoiceDraftPhase.recording;
      });
      _recording
        ..reset()
        ..start();
      _clock = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!_current) {
          _invalidate();
        } else {
          setState(() {});
        }
      });
      final early = _earlySignal;
      _earlySignal = null;
      if (early != null) _onCaptureSignal(early);
    } on Object {
      _failure();
    }
  }

  void _onCaptureSignal(ChatVoiceCaptureSignal signal) {
    if (!_current || signal.scope != _scope) return;
    if (_capturePhase == VoiceDraftPhase.starting && _captureId == null) {
      _earlySignal = signal;
      return;
    }
    if (signal.id != _captureId) return;
    if (signal.event == ChatVoiceCaptureEvent.ready) {
      _recording.stop();
      _clock?.cancel();
      setState(() {}); // Finishing still needs an explicit tap.
    } else {
      _captureId = null;
      _failure();
    }
  }

  Future<void> _stop() async {
    final id = _captureId;
    if (!_current || id == null || _capturePhase != VoiceDraftPhase.recording) {
      return;
    }
    _recording.stop();
    _clock?.cancel();
    setState(() => _capturePhase = VoiceDraftPhase.stopping);
    try {
      final bytes = await _capture.finish(_scope, id);
      if (!_current || _captureId != id) {
        bytes.fillRange(0, bytes.length, 0);
        return;
      }
      setState(() {
        _captureId = null;
        _pcm = bytes;
        _capturePhase = VoiceDraftPhase.preview;
      });
    } on Object {
      _failure();
    }
  }

  Future<void> _play() async {
    final pcm = _pcm;
    if (!_current || pcm == null || _previewBusy || _sending) return;
    setState(() => _previewBusy = true);
    try {
      final cancel = _previewCancel ??= VoicePlaybackCancellation();
      if (_preview == null) {
        final wave = chatVoiceLocalWave(pcm);
        try {
          final player = await _speaker.open(
            scope: _scope,
            frames: pcm.length ~/ chatVoiceFrameBytes,
            wave: wave,
            isCurrent: () => _current && identical(_pcm, pcm),
            whenRevoked: cancel.whenRevoked,
          );
          if (!_current || !identical(_pcm, pcm)) {
            player.revoke();
            await player.close();
            return;
          }
          _preview = player;
          _previewEnded = player.ended.listen(
            (episode) {
              if (!_current ||
                  !identical(_preview, player) ||
                  !identical(_playEpisode, episode)) {
                return;
              }
              setState(() {
                _playEpisode = null;
                _needsRestart = true;
                _position = 0;
                _capturePhase = VoiceDraftPhase.preview;
              });
            },
            onError: (Object _, StackTrace _) {
              if (_current && identical(_preview, player)) {
                unawaited(_closePreview().onError((Object _, StackTrace _) {}));
                _failure();
              }
            },
          );
        } finally {
          wave.fillRange(0, wave.length, 0);
        }
      }
      final player = _preview!;
      if (_needsRestart) {
        await player.seekSample(0, cancel);
        _needsRestart = false;
      }
      final episode = _playEpisode = Object();
      await player.play(episode, cancel);
      if (_current && identical(_playEpisode, episode)) {
        setState(() => _capturePhase = VoiceDraftPhase.playing);
      }
    } on Object {
      _failure();
    } finally {
      if (mounted && !_retired) setState(() => _previewBusy = false);
    }
  }

  Future<void> _pause() async {
    final player = _preview;
    final cancel = _previewCancel;
    if (!_current || player == null || cancel == null || _previewBusy) return;
    setState(() => _previewBusy = true);
    try {
      await player.pause(cancel);
      if (_current) setState(() => _capturePhase = VoiceDraftPhase.preview);
    } on Object {
      _failure();
    } finally {
      if (mounted && !_retired) setState(() => _previewBusy = false);
    }
  }

  Future<void> _seek(Duration position) async {
    final player = _preview;
    final cancel = _previewCancel;
    final pcm = _pcm;
    if (!_current ||
        pcm == null ||
        player == null ||
        cancel == null ||
        _capturePhase != VoiceDraftPhase.preview ||
        _previewBusy) {
      return;
    }
    final frame = (position.inMilliseconds * (chatVoiceSampleRate ~/ 1000))
        .clamp(0, pcm.length ~/ chatVoiceFrameBytes - 1);
    setState(() => _previewBusy = true);
    try {
      await player.seekSample(frame, cancel);
      if (_current) {
        setState(() {
          _needsRestart = false;
          _position = frame;
        });
      }
    } on Object {
      _failure();
    } finally {
      if (mounted && !_retired) setState(() => _previewBusy = false);
    }
  }

  Future<void> _closePreview() async {
    final player = _preview;
    final events = _previewEnded;
    _preview = null;
    _playEpisode = null;
    _previewEnded = null;
    _previewCancel?.revoke();
    _previewCancel = null;
    player?.revoke();
    await events?.cancel();
    await player?.close();
  }

  void _wipeDraft() {
    final bytes = _pcm;
    _pcm = null;
    bytes?.fillRange(0, bytes.length, 0);
  }

  Future<void> _send() async {
    if (!_current ||
        _sending ||
        _previewBusy ||
        (_delivery == null && _pcm == null)) {
      return;
    }
    setState(() {
      _sending = true;
      _sendProgress = null;
      _sendFailed = false;
    });
    try {
      await _closePreview();
      if (!_current) return;
      final delivery = _delivery ??= ChatVoiceDelivery(
        wire: ref.read(chatVoiceWireClientProvider),
        chatId: widget.chat,
        owner: widget.owner,
        senderId: widget.sender,
        pcm: _pcm!,
        isCurrent: () => _current,
      );
      _wipeDraft();
      final message = await delivery.submit(
        onProgress: (staged, total) {
          if (_current && total > 0) {
            setState(
              () => _sendProgress = staged >= total
                  ? null
                  : (staged / total).clamp(0.0, 1.0),
            );
          }
        },
      );
      if (mounted && _current) {
        Navigator.of(context).pop<MessageOutput>(message);
      }
    } on Object {
      if (_current) setState(() => _sendFailed = true);
    } finally {
      if (mounted && !_retired) setState(() => _sending = false);
    }
  }

  void _failure() {
    if (!_current) return;
    _recording.stop();
    _clock?.cancel();
    setState(() => _capturePhase = VoiceDraftPhase.failed);
  }

  void _invalidate() {
    if (_retired) return;
    _retired = true;
    _recording.stop();
    _clock?.cancel();
    _captureId = null;
    _delivery?.close();
    _delivery = null;
    unawaited(_capture.invalidate(_scope));
    unawaited(_closePreview().onError((Object _, StackTrace _) {}));
    _wipeDraft();
  }

  void _dismiss() {
    _invalidate();
    Navigator.of(context).pop();
  }

  static String _stamp(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final usable = _current && _activated && !_previewBusy;
    final preview = _pcm;
    return AlertDialog(
      title: Text(l.chatVoiceRecord),
      scrollable: true,
      content: !_retired && !_sending && !_sendFailed
          ? VoiceDraftControls(
              phase: _capturePhase,
              labels: (
                record: l.chatVoiceRecord,
                requestPermission: l.chatVoicePermission,
                waitingForPermission: l.chatVoicePermissionWait,
                starting: l.chatVoiceStart,
                stop: l.chatVoiceStop,
                stopping: l.chatVoiceStopWait,
                play: l.chatVoicePlay,
                pause: l.chatVoicePause,
                seek: l.chatVoicePosition,
                discard: l.chatVoiceDiscard,
                retry: l.chatVoiceRetry,
                progress: (elapsed, limit) =>
                    '${_stamp(elapsed)} / ${_stamp(limit)}',
                position: (current, total) =>
                    '${_stamp(current)} / ${_stamp(total)}',
              ),
              needsPermission: !_permission,
              elapsed: _recording.elapsed,
              duration: Duration(
                microseconds:
                    (preview?.length ?? 0) *
                    1000000 ~/
                    (chatVoiceFrameBytes * chatVoiceSampleRate),
              ),
              position: Duration(
                microseconds: _position * 1000000 ~/ chatVoiceSampleRate,
              ),
              error: l.chatVoiceUnavailable,
              onPermission: usable ? _requestPermission : null,
              onStart: usable ? _start : null,
              onStop: usable ? _stop : null,
              onPlay: usable ? _play : null,
              onPause: usable ? _pause : null,
              onSeek:
                  usable &&
                      _preview != null &&
                      _capturePhase == VoiceDraftPhase.preview
                  ? _seek
                  : null,
              onDiscard: null,
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _sending
                        ? l.chatVoiceSending
                        : _sendFailed
                        ? l.chatVoiceNotDelivered
                        : l.chatVoiceUnavailable,
                  ),
                ),
                if (_sending) LinearProgressIndicator(value: _sendProgress),
              ],
            ),
      actions: [
        TextButton(onPressed: _dismiss, child: Text(l.chatVoiceDiscard)),
        if (!_retired && (preview != null || _delivery != null))
          FilledButton(
            onPressed: usable && !_sending ? _send : null,
            child: Text(_sendFailed ? l.chatVoiceRetry : l.chatSend),
          ),
      ],
    );
  }
}
