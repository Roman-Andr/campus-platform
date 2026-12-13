import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../application/voice_playback_controller.dart';
import 'chat_voice_wire_client.dart';

/// Must be a synchronous route-scoped canonical message lookup, never a
/// resolver of URLs, cached payloads, or unscoped attachment IDs.
typedef ResolveVoiceFeedSource = ChatVoiceReadSource? Function(
  VoicePlaybackScope scope,
  VoiceParent parent,
);

/// Opens paused, in memory, with no network/file work. The borrowed bytes
/// remain valid until the playback player actually drains. Must never start
/// effects on open, and must honor revocation even during async open/play.
typedef OpenVerifiedVoicePlayer = Future<VoicePlaybackPlayer> Function(
  Uint8List canonicalWave,
  int frameCount,
  VoicePlaybackCancellation cancel,
);

FetchVoicePlayback createChatVoiceFeedFetcher({
  required ChatVoiceWireClient wire,
  required ResolveVoiceFeedSource resolve,
  required OpenVerifiedVoicePlayer openPaused,
}) => (scope, parent, cancel) async {
  final source = resolve(scope, parent);
  if (cancel.revoked ||
      source == null ||
      parent.chatId != scope.chatId ||
      source.chatId != parent.chatId ||
      source.messageId != parent.messageId ||
      source.voiceId != parent.attachmentId) {
    throw StateError('Chat voice message is unavailable');
  }
  final token = CancelToken();
  unawaited(
    cancel.whenRevoked.then((_) => token.cancel('Voice playback revoked')),
  );
  if (cancel.revoked) {
    token.cancel('Voice playback revoked');
    throw StateError('Chat voice message is unavailable');
  }
  final wave = await wire.download(source, scope.account, token);
  var handedOff = false;
  try {
    if (cancel.revoked ||
        resolve(scope, parent) != source ||
        wave.source != source) {
      throw StateError('Chat voice message is unavailable');
    }
    final asset = _FeedVoiceAsset(
      parent,
      wave,
      openPaused,
      () => resolve(scope, parent) == source,
    );
    handedOff = true;
    return asset;
  } finally {
    if (!handedOff) wave.close();
  }
};

final class _FeedVoiceAsset implements VoicePlaybackAsset {
  _FeedVoiceAsset(
    this.parent,
    this._wave,
    this._openPaused,
    this._sourceCurrent,
  );

  @override
  final VoiceParent parent;

  final ChatVoiceVerifiedWave _wave;
  final OpenVerifiedVoicePlayer _openPaused;
  final bool Function() _sourceCurrent;
  bool _revoked = false;
  bool _opened = false;

  @override
  VoiceWireProfile get profile => VoiceWireProfile.canonicalPcm16leMono16000;

  @override
  int get sampleCount => _wave.source.frameCount;

  @override
  int get measuredPayloadBytes => _wave.measuredPayloadBytes;

  @override
  int get measuredEnvelopeBytes => _wave.measuredEnvelopeBytes;

  @override
  Future<VoicePlaybackPlayer> open(VoicePlaybackCancellation cancel) {
    if (_revoked || _opened || cancel.revoked || !_sourceCurrent()) {
      throw StateError('Chat voice message is unavailable');
    }
    _opened = true;
    // A pending opener must return a paused player even on a simultaneous
    // revoke; the controller will then revoke/close it without playing.
    return _openPaused(_wave.bytesForDecoder, sampleCount, cancel);
  }

  @override
  void revoke() => _revoked = true;

  @override
  Future<void> close() async {
    _revoked = true;
    _wave.close();
  }
}
