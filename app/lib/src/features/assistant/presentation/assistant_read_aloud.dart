import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/l10n.dart';
import 'assistant_speech_text.dart';

const _speechChannel = MethodChannel('campus/assistant_speech');

enum _SpeechMode { idle, playing, paused, unavailable, tooLong }

typedef _SpeechState = ({String? answerId, _SpeechMode mode, bool pending});

/// Screen-owned playback. A unique request identity scopes native commands.
class AssistantSpeechController extends ValueNotifier<_SpeechState> {
  AssistantSpeechController()
    : super((answerId: null, mode: _SpeechMode.idle, pending: false));

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String? _requestId;
  bool _disposed = false;

  Future<void> play(
    String answerId,
    List<String>? chunks,
    String language,
  ) async {
    if (_disposed) return;
    if (_requestId case final previous?) {
      unawaited(_stopNative(previous));
    }
    _requestId = null;
    if (chunks == null || chunks.isEmpty) {
      value = (
        answerId: answerId,
        mode: chunks == null ? _SpeechMode.tooLong : _SpeechMode.unavailable,
        pending: false,
      );
      return;
    }
    final request = _requestId = const Uuid().v7();
    value = (answerId: answerId, mode: _SpeechMode.playing, pending: false);
    try {
      await _speechChannel.invokeMethod<String>('play', {
        'id': request,
        'language': language,
        'chunks': chunks,
      });
      _finish(request, _SpeechMode.idle);
    } on PlatformException {
      _finish(request, _SpeechMode.unavailable);
    } on MissingPluginException {
      _finish(request, _SpeechMode.unavailable);
    }
  }

  Future<void> _toggle(
    String method,
    _SpeechMode next,
    _SpeechMode from,
  ) async {
    final request = _requestId;
    if (_disposed || request == null || value.pending || value.mode != from) {
      return;
    }
    final answerId = value.answerId;
    value = (answerId: answerId, mode: from, pending: true);
    try {
      final ok = await _speechChannel.invokeMethod<bool>(method, {
        'id': request,
      });
      if (_requestId != request || _disposed) return;
      if (ok == true) {
        value = (answerId: answerId, mode: next, pending: false);
      } else {
        _commandFailed(request);
      }
    } on PlatformException {
      _commandFailed(request);
    } on MissingPluginException {
      _commandFailed(request);
    }
  }

  void _commandFailed(String request) {
    if (_requestId != request || _disposed) return;
    unawaited(_stopNative(request));
    _finish(request, _SpeechMode.unavailable);
  }

  void _finish(String request, _SpeechMode mode) {
    if (_requestId != request || _disposed) return;
    _requestId = null;
    value = (answerId: value.answerId, mode: mode, pending: false);
  }

  Future<void> pause() =>
      _toggle('pause', _SpeechMode.paused, _SpeechMode.playing);

  Future<void> resume() =>
      _toggle('resume', _SpeechMode.playing, _SpeechMode.paused);

  void retainVisibleAnswers(Iterable<String> answerIds) {
    if (_requestId != null && !answerIds.contains(value.answerId)) stop();
  }

  void stop() {
    if (_requestId case final request?) unawaited(_stopNative(request));
    _requestId = null;
    if (!_disposed) {
      value = (answerId: null, mode: _SpeechMode.idle, pending: false);
    }
  }

  static Future<void> _stopNative(String request) async {
    try {
      await _speechChannel.invokeMethod<void>('stop', {'id': request});
    } on PlatformException {
      // The Activity also interrupts speech when it leaves the foreground.
    } on MissingPluginException {
      // Only Android implements this channel.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

class AssistantReadAloud extends StatelessWidget {
  const AssistantReadAloud({
    required this.controller,
    required this.answerId,
    required this.answer,
    super.key,
  });

  final AssistantSpeechController controller;
  final String answerId;
  final String answer;

  @override
  Widget build(BuildContext context) {
    if (!AssistantSpeechController.supported) return const SizedBox.shrink();
    final l10n = context.l10n;
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, state, _) {
        final mode = state.answerId == answerId ? state.mode : _SpeechMode.idle;
        final active =
            mode == _SpeechMode.playing || mode == _SpeechMode.paused;
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (active) ...[
              IconButton(
                tooltip: mode == _SpeechMode.playing
                    ? l10n.assistantSpeechPause
                    : l10n.assistantSpeechResume,
                icon: Icon(
                  mode == _SpeechMode.playing ? Icons.pause : Icons.play_arrow,
                ),
                onPressed: state.pending
                    ? null
                    : (mode == _SpeechMode.playing
                          ? controller.pause
                          : controller.resume),
              ),
              IconButton(
                tooltip: l10n.assistantSpeechStop,
                icon: const Icon(Icons.stop),
                onPressed: controller.stop,
              ),
            ] else
              IconButton(
                tooltip: l10n.assistantSpeechPlay,
                icon: const Icon(Icons.volume_up_outlined),
                onPressed: () => controller.play(
                  answerId,
                  assistantSpeechChunks(answer, l10n),
                  Localizations.localeOf(context).languageCode,
                ),
              ),
            if (mode == _SpeechMode.unavailable || mode == _SpeechMode.tooLong)
              Text(
                mode == _SpeechMode.tooLong
                    ? l10n.assistantSpeechTooLong
                    : l10n.assistantSpeechUnavailable,
              ),
          ],
        );
      },
    );
  }
}
