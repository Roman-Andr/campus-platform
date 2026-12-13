import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../application/voice_playback_controller.dart';
import 'chat_voice_wire_client.dart';

final chatVoiceAndroidPlayerProvider = Provider<ChatVoiceAndroidPlayer>((ref) {
  final player = ChatVoiceAndroidPlayer();
  ref.onDispose(player.dispose);
  return player;
});

/// A paused, bound in-memory Android player. No URLs, files or auto play.
final class ChatVoiceAndroidPlayer {
  ChatVoiceAndroidPlayer({
    this._channel = const MethodChannel('campus/chat_voice_playback'),
  });

  final MethodChannel _channel;
  final _leases = <String, _NativeVoiceLease>{};
  bool _listening = false;
  bool _poisoned = false;
  static const _commandDeadline = Duration(seconds: 12);

  Future<bool> available() async {
    if (_poisoned ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      return await _channel
              .invokeMethod<bool>('available')
              .timeout(_commandDeadline) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<VoicePlaybackPlayer> open({
    required String scope,
    required int frames,
    required Uint8List wave,
    required bool Function() isCurrent,
    required Future<void> whenRevoked,
  }) async {
    if (_poisoned ||
        !isCurrent() ||
        frames < 1 ||
        wave.length > chatVoiceMaximumWaveBytes ||
        wave.length !=
            chatVoiceCanonicalHeaderBytes + frames * chatVoiceFrameBytes) {
      throw StateError('Voice playback is not available');
    }
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler(_signal);
    }
    final id = const Uuid().v7();
    final lease = _NativeVoiceLease(this, scope, id, isCurrent);
    _leases[id] = lease;
    unawaited(whenRevoked.then((_) => lease.revoke()));
    try {
      await _request('bind', {'scope': scope});
      lease._requireCurrent();
      await _request('open', {...lease._args, 'frames': frames, 'wav': wave});
      lease._requireCurrent();
      return lease;
    } on Object {
      await lease.close(); // Await retirement even for a cancelled native open.
      rethrow;
    }
  }

  Future<void> _request(String method, Map<String, Object> args) async {
    if (await _channel
            .invokeMethod<bool>(method, args)
            .timeout(_commandDeadline) !=
        true) {
      throw StateError('Voice playback is not available');
    }
  }

  Future<void> _signal(MethodCall call) async {
    final args = call.arguments;
    if (call.method != 'state' || args is! Map<Object?, Object?>) return;
    final lease = _leases[args['id']];
    if (lease == null || lease._retired || args['scope'] != lease._scope) {
      return;
    }
    if (args['status'] == 'unavailable') {
      lease._ended.addError(StateError('Voice playback ended unexpectedly'));
    } else if (args['status'] == 'ended' &&
        args['episode'] == lease._episodeId) {
      final episode = lease._episode;
      lease._episode = null;
      lease._episodeId = null;
      if (episode != null) lease._ended.add(episode);
    }
  }

  void dispose() {
    if (_listening) _channel.setMethodCallHandler(null);
    for (final lease in _leases.values.toList()) {
      lease.revoke();
      unawaited(lease.close().onError((Object _, StackTrace _) {}));
    }
  }
}

final class _NativeVoiceLease implements VoicePlaybackPlayer {
  _NativeVoiceLease(this._host, this._scope, this._id, this._isCurrent);

  final ChatVoiceAndroidPlayer _host;
  final String _scope;
  final String _id;
  final bool Function() _isCurrent;
  final _ended = StreamController<Object>.broadcast();
  Object? _episode;
  String? _episodeId;
  bool _retired = false;
  Future<void>? _closing;

  Map<String, Object> get _args => {'scope': _scope, 'id': _id};

  @override
  Stream<Object> get ended => _ended.stream;

  @override
  Future<void> play(Object episode, VoicePlaybackCancellation cancel) async {
    _requireCurrent(cancel);
    final id = const Uuid().v7();
    _episode = episode;
    _episodeId = id;
    await _host._request('play', {..._args, 'episode': id});
    _requireCurrent(cancel);
  }

  @override
  Future<void> pause(VoicePlaybackCancellation cancel) async {
    _requireCurrent(cancel);
    final id = _episodeId;
    if (id == null) return;
    _episodeId = null;
    _episode = null;
    await _host._request('pause', {..._args, 'episode': id});
    _requireCurrent(cancel);
  }

  @override
  Future<void> seekSample(int index, VoicePlaybackCancellation cancel) async {
    _requireCurrent(cancel);
    await _host._request('seek', {..._args, 'sample': index});
    _requireCurrent(cancel);
  }

  @override
  void revoke() {
    if (_retired) return;
    _retired = true;
    _episode = null;
    _episodeId = null;
    unawaited(
      _host._channel
          .invokeMethod<void>('revoke', _args)
          .onError((Object _, StackTrace _) {}),
    );
  }

  @override
  Future<void> close() => _closing ??= _release();

  Future<void> _release() async {
    revoke();
    _host._leases.remove(_id);
    try {
      await _host._channel
          .invokeMethod<void>('release', _args)
          .timeout(ChatVoiceAndroidPlayer._commandDeadline);
    } on Object {
      // A hung platform acknowledgement is not evidence of released audio.
      // Do not open further clips on this host. The native process slot also
      // remains held until AudioTrack cleanup has actually completed.
      _host._poisoned = true;
      rethrow;
    } finally {
      unawaited(_ended.close());
    }
  }

  void _requireCurrent([VoicePlaybackCancellation? cancel]) {
    if (_retired || cancel?.revoked == true || !_isCurrent()) {
      revoke();
      throw StateError('Voice playback scope closed');
    }
  }
}
