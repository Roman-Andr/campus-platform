import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';

enum VoiceDraftPhase {
  idle,
  requestingPermission,
  starting,
  recording,
  stopping,
  preview,
  playing,
  failed,
}

typedef VoiceDraftLabels = ({
  String record,
  String requestPermission,
  String waitingForPermission,
  String starting,
  String stop,
  String stopping,
  String play,
  String pause,
  String seek,
  String discard,
  String retry,
  String Function(Duration elapsed, Duration limit) progress,
  String Function(Duration position, Duration duration) position,
});

/// Local capture controls only; the ordinary composer owns the Send action.
class VoiceDraftControls extends StatelessWidget {
  const VoiceDraftControls({
    required this.phase,
    required this.labels,
    required this.onDiscard,
    this.elapsed = Duration.zero,
    this.duration = Duration.zero,
    this.position = Duration.zero,
    this.needsPermission = false,
    this.error,
    this.onPermission,
    this.onStart,
    this.onStop,
    this.onPlay,
    this.onPause,
    this.onSeek,
    this.onRetry,
    super.key,
  });

  static const limit = Duration(seconds: 60);
  final VoiceDraftPhase phase;
  final VoiceDraftLabels labels;
  final Duration elapsed;
  final Duration duration;
  final Duration position;
  final bool needsPermission;
  final String? error;
  final VoidCallback? onPermission;
  final VoidCallback? onStart;
  final VoidCallback? onStop;
  final VoidCallback? onPlay;
  final VoidCallback? onPause;
  final ValueChanged<Duration>? onSeek;
  final VoidCallback? onDiscard;
  final VoidCallback? onRetry;

  static double _milliseconds(Duration value, double upper) =>
      value.inMilliseconds.clamp(0, upper).toDouble();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cap = limit.inMilliseconds.toDouble();
    final max = _milliseconds(duration, cap);
    final current = _milliseconds(position, max);
    final used = _milliseconds(elapsed, cap);
    final preview =
        phase == VoiceDraftPhase.preview || phase == VoiceDraftPhase.playing;
    final playing = phase == VoiceDraftPhase.playing;
    final status = switch (phase) {
      VoiceDraftPhase.requestingPermission => labels.waitingForPermission,
      VoiceDraftPhase.starting => labels.starting,
      VoiceDraftPhase.stopping => labels.stopping,
      VoiceDraftPhase.failed => error,
      _ => null,
    };
    final actions = <Widget>[
      if (phase == VoiceDraftPhase.idle)
        needsPermission
            ? TextButton(
                onPressed: onPermission,
                child: Text(labels.requestPermission),
              )
            : TextButton(onPressed: onStart, child: Text(labels.record)),
      if (phase == VoiceDraftPhase.recording)
        TextButton(onPressed: onStop, child: Text(labels.stop)),
      if (preview)
        TextButton(
          onPressed: playing ? onPause : onPlay,
          child: Text(playing ? labels.pause : labels.play),
        ),
      if (phase == VoiceDraftPhase.failed && onRetry != null)
        TextButton(onPressed: onRetry, child: Text(labels.retry)),
      if (phase != VoiceDraftPhase.idle && onDiscard != null)
        TextButton(onPressed: onDiscard, child: Text(labels.discard)),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (status != null)
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              style: phase == VoiceDraftPhase.failed
                  ? TextStyle(color: theme.colorScheme.error)
                  : null,
            ),
          ),
        if (phase == VoiceDraftPhase.recording) ...[
          Text(labels.progress(Duration(milliseconds: used.round()), limit)),
          // The adjacent visible timer is already accessible. Do not announce
          // high-frequency progress changes as a live region.
          ExcludeSemantics(child: LinearProgressIndicator(value: used / cap)),
        ],
        if (preview && max > 0) ...[
          Text(labels.seek),
          Semantics(
            label: labels.seek,
            child: Slider(
              key: const ValueKey('chat-voice-seek'),
              max: max,
              value: current,
              semanticFormatterCallback: (value) => labels.position(
                Duration(milliseconds: value.round()),
                Duration(milliseconds: max.round()),
              ),
              onChanged: onSeek == null
                  ? null
                  : (value) => onSeek!(Duration(milliseconds: value.round())),
            ),
          ),
        ],
        if (actions.isNotEmpty)
          Wrap(
            spacing: CampusSpace.xs,
            runSpacing: CampusSpace.xs,
            children: actions,
          ),
      ],
    );
  }
}
