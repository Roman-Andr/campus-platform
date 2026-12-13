import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_voice_wire_client.dart';

enum ChatVoiceCaptureEvent { ready, failed, discarded }

typedef ChatVoiceCaptureSignal = ({
  String scope,
  int id,
  ChatVoiceCaptureEvent event,
});

abstract interface class ChatVoiceCapture {
  Stream<ChatVoiceCaptureSignal> get events;
  Future<bool> available();
  Future<void> activate(String scope);
  Future<bool> hasPermission(String scope);
  Future<bool> requestPermission(String scope);
  Future<int> start(String scope);
  Future<Uint8List> finish(String scope, int id);
  Future<void> invalidate(String scope);
}

final chatVoiceCaptureProvider = Provider<ChatVoiceCapture>((ref) {
  final port = AndroidChatVoiceCapture();
  ref.onDispose(port.dispose);
  return port;
});

final chatVoiceCaptureAvailableProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(chatVoiceCaptureProvider).available(),
);

/// No automatic calls to capture or request permission. Only a foreground
/// composer with the current opaque scope can start or retrieve a draft.
final class AndroidChatVoiceCapture implements ChatVoiceCapture {
  AndroidChatVoiceCapture({
    this._channel = const MethodChannel('campus/chat_voice_capture'),
  });

  final MethodChannel _channel;
  final _events = StreamController<ChatVoiceCaptureSignal>.broadcast();
  var _listening = false;

  @override
  Stream<ChatVoiceCaptureSignal> get events => _events.stream;

  @override
  Future<bool> available() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false; // Older shell or build without the Android bridge.
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> activate(String scope) async {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler(_signal);
    }
    await _channel.invokeMethod<void>('activate', _args(scope));
  }

  @override
  Future<bool> hasPermission(String scope) async =>
      await _channel.invokeMethod<bool>('permissionStatus', _args(scope)) ??
      false;

  @override
  Future<bool> requestPermission(String scope) async =>
      await _channel.invokeMethod<bool>('requestPermission', _args(scope)) ??
      false;

  @override
  Future<int> start(String scope) async {
    final id = await _channel.invokeMethod<int>('start', _args(scope));
    if (id == null || id < 1) throw const FormatException('Invalid capture ID');
    return id;
  }

  @override
  Future<Uint8List> finish(String scope, int id) async {
    final pcm = await _channel.invokeMethod<Uint8List>(
      'finish',
      _args(scope, id),
    );
    if (pcm == null ||
        pcm.isEmpty ||
        pcm.length.isOdd ||
        pcm.length > chatVoiceMaximumPcmBytes) {
      pcm?.fillRange(0, pcm.length, 0);
      throw const FormatException('Invalid voice draft');
    }
    return pcm;
  }

  @override
  Future<void> invalidate(String scope) async {
    try {
      await _channel.invokeMethod<void>('invalidate', _args(scope));
    } on PlatformException {
      // Android also clears the resource in its own lifecycle.
    } on MissingPluginException {
      // An already detached engine has nothing to invalidate.
    }
  }

  Future<void> _signal(MethodCall call) async {
    final event = switch (call.method) {
      'captureReady' => ChatVoiceCaptureEvent.ready,
      'captureFailed' => ChatVoiceCaptureEvent.failed,
      'captureDiscarded' => ChatVoiceCaptureEvent.discarded,
      _ => null,
    };
    final args = call.arguments;
    if (event == null || args is! Map<Object?, Object?> || _events.isClosed) {
      return;
    }
    final scope = args['scope'];
    final id = args['captureId'];
    if (scope is String && id is int && id > 0) {
      _events.add((scope: scope, id: id, event: event));
    }
  }

  static Map<String, Object> _args(String scope, [int? id]) => {
    'scope': scope,
    'captureId': ?id,
  };

  void dispose() {
    if (_listening) _channel.setMethodCallHandler(null);
    unawaited(_events.close());
  }
}
