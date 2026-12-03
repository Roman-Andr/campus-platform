import 'dart:async';

import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/qr/presentation/qr_camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Camera texture and command completion are entirely synthetic.
class SyntheticScannerPlatform extends MobileScannerPlatform {
  SyntheticScannerPlatform({this.firstStart, this.firstStop});

  final Completer<void>? firstStart;
  final Completer<void>? firstStop;
  final commands = <String>[];

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() =>
      const ColoredBox(color: Color(0xff19232b), child: SizedBox.expand());

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    final initial = commands.isEmpty;
    commands.add('start');
    if (initial) await firstStart?.future;
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(360, 360),
    );
  }

  @override
  Future<void> stop() async {
    commands.add('stop');
    await firstStop?.future;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets(
    'camera restarts when foreground returns during a deferred stop',
    (tester) async {
      final started = Completer<void>();
      final stopped = Completer<void>();
      final camera = SyntheticScannerPlatform(
        firstStart: started,
        firstStop: stopped,
      );
      final previous = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = camera;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        MobileScannerPlatform.instance = previous;
        debugDefaultTargetPlatformOverride = null;
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) =>
                ConfirmationCameraFrame(child: buildQrCamera(context, (_) {})),
          ),
        ),
      );
      await tester.pump();
      expect(camera.commands, ['start']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      started.complete();
      await tester.pump();
      expect(camera.commands, ['start', 'stop']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(camera.commands, ['start', 'stop']);
      stopped.complete();
      await tester.pump();
      expect(camera.commands, ['start', 'stop', 'start']);
      expect(
        tester
            .widget<MobileScanner>(find.byType(MobileScanner))
            .controller!
            .value
            .isRunning,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
