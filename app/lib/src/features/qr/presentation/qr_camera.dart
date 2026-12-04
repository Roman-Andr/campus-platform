import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/telegram/telegram_mini_app.dart';
import 'confirmation_privacy.dart';

/// Builds the camera area of the scanner screen; tests replace it to feed a
/// scanned code without a camera.
typedef QrCameraBuilder = Widget Function(
  BuildContext context,
  ValueChanged<String> onDetect,
);

/// The camera of the scanner screen.
final qrCameraBuilderProvider = Provider<QrCameraBuilder>(
  (ref) => buildQrCamera,
);

/// Whether the camera scanner supports the running platform.
///
/// Android is the target of the online QR scenario; the other supported
/// platforms of the plugin get the same camera, and desktop Linux, Windows and
/// other builds show an explanation instead of a broken preview.
bool qrCameraSupported([TargetPlatform? platform]) =>
    kIsWeb ||
    switch (platform ?? defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => true,
      _ => false,
    };

/// Meeting scans use the mobile camera; web and desktop use code entry.
bool get meetingQrCameraSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Telegram supplies its own scanner when running inside a Mini App.
final meetingQrScannerProvider = Provider<bool>(
  (ref) =>
      ref.watch(telegramMiniAppProvider)?.canScanQr ?? meetingQrCameraSupported,
);

/// A shared bounded frame for an online, offline, or attendance camera.
class ConfirmationCameraFrame extends StatelessWidget {
  const ConfirmationCameraFrame({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
        child: AspectRatio(aspectRatio: 1, child: child),
      ),
    ),
  );
}

/// The live camera preview that reports a scanned QR code.
Widget buildQrCamera(BuildContext context, ValueChanged<String> onDetect) {
  if (!qrCameraSupported()) {
    return Center(
      child: InlineNotice(
        message: context.l10n.qrScannerCameraUnsupported,
        leadingIcon: Icons.videocam_off_outlined,
      ),
    );
  }
  return PrivateConfirmation(
    keepMountedWhenInactive: true,
    placeholder: const Center(child: Icon(Icons.lock_outline)),
    child: _CameraPreview(onDetect: onDetect),
  );
}

class _CameraPreview extends StatefulWidget {
  const _CameraPreview({required this.onDetect});

  final ValueChanged<String> onDetect;

  @override
  State<_CameraPreview> createState() => _CameraPreviewState();
}

class _CameraPreviewState extends State<_CameraPreview>
    with WidgetsBindingObserver {
  bool _reconciling = false;
  int _request = 0;
  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    autoStart: false,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reconcileCamera();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _reconcileCamera();

  void _reconcileCamera() {
    _request++;
    if (!_reconciling) unawaited(_applyCameraState());
  }

  Future<void> _applyCameraState() async {
    _reconciling = true;
    try {
      while (mounted) {
        final foreground = _foreground;
        if (_controller.value.isRunning == foreground) return;
        final request = _request;
        try {
          if (foreground) {
            await _controller.start();
          } else {
            await _controller.stop();
          }
        } on MobileScannerException {
          // The preview presents the controller's recoverable error.
        }
        // A lifecycle event during a command may have changed the target.
        // Retry a failed command only for a new lifecycle or user request.
        if (_foreground == foreground && request == _request) return;
      }
    } finally {
      _reconciling = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _handle(BarcodeCapture capture) {
    if (!_foreground || !mounted) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.isNotEmpty) {
        widget.onDetect(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return MobileScanner(
      controller: _controller,
      onDetect: _handle,
      overlayBuilder: (context, _) => const IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox.expand(child: CustomPaint(painter: _Viewfinder())),
        ),
      ),
      errorBuilder: (context, error) {
        final denied =
            error.errorCode == MobileScannerErrorCode.permissionDenied;
        final unsupported =
            error.errorCode == MobileScannerErrorCode.unsupported;
        return Center(
          child: SingleChildScrollView(
            padding: CampusSpace.page,
            child: InlineNotice(
              message: denied
                  ? l.qrScannerCameraDenied
                  : unsupported
                  ? l.qrScannerCameraUnsupported
                  : l.qrScannerCameraError,
              tone: NoticeTone.warning,
              leadingIcon: Icons.videocam_off_outlined,
              action: unsupported
                  ? null
                  : Wrap(
                      children: [
                        TextButton(
                          onPressed: _reconcileCamera,
                          child: Text(l.errorRetry),
                        ),
                        if (denied &&
                            !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android)
                          TextButton(
                            onPressed: openConfirmationCameraSettings,
                            child: Text(l.settingsTitle),
                          ),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _Viewfinder extends CustomPainter {
  const _Viewfinder();

  @override
  void paint(Canvas canvas, Size size) {
    final guide = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * .64,
      height: size.height * .64,
    );
    final path = Path();
    const length = CampusSpace.lg;
    for (final (corner, dx, dy) in [
      (guide.topLeft, 1, 1),
      (guide.topRight, -1, 1),
      (guide.bottomLeft, 1, -1),
      (guide.bottomRight, -1, -1),
    ]) {
      path
        ..moveTo(corner.dx, corner.dy + dy * length)
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(corner.dx + dx * length, corner.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _Viewfinder oldDelegate) => false;
}
