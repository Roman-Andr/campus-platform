import 'package:campus/src/features/chat/presentation/voice_draft_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final labels = (
    record: 'Record',
    requestPermission: 'Allow microphone',
    waitingForPermission: 'Waiting for permission',
    starting: 'Starting',
    stop: 'Stop',
    stopping: 'Stopping',
    play: 'Play',
    pause: 'Pause',
    seek: 'Position',
    discard: 'Discard',
    retry: 'Retry',
    progress: (Duration elapsed, Duration limit) =>
        '${elapsed.inSeconds}/${limit.inSeconds}',
    position: (Duration played, Duration total) =>
        '${played.inSeconds}/${total.inSeconds}',
  );

  testWidgets('permission, start and playback are separate gestures', (
    tester,
  ) async {
    var permission = 0;
    var record = 0;
    var play = 0;
    Duration? seek;
    Future<void> show(VoiceDraftPhase phase, {bool needsPermission = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VoiceDraftControls(
                phase: phase,
                labels: labels,
                onDiscard: null,
                elapsed: const Duration(seconds: 120),
                duration: const Duration(seconds: 40),
                position: const Duration(seconds: 120),
                needsPermission: needsPermission,
                onPermission: () => permission++,
                onStart: () => record++,
                onPlay: () => play++,
                onSeek: (value) => seek = value,
              ),
            ),
          ),
        );

    await show(VoiceDraftPhase.idle, needsPermission: true);
    await tester.tap(find.text(labels.requestPermission));
    expect((permission, record, play), (1, 0, 0));
    await show(VoiceDraftPhase.requestingPermission);
    expect(find.text(labels.waitingForPermission), findsOneWidget);
    await show(VoiceDraftPhase.idle);
    expect(record, 0);
    await tester.tap(find.text(labels.record));
    expect(record, 1);
    await show(VoiceDraftPhase.recording);
    expect(find.text('60/60'), findsOneWidget);
    await show(VoiceDraftPhase.preview);
    expect(play, 0);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, slider.max);
    slider.onChanged!(2000);
    expect(seek, const Duration(seconds: 2));
    await tester.tap(find.text(labels.play));
    expect(play, 1);
  });
}
