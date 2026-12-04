import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/telegram/telegram_mini_app.dart';

/// Uses the native Telegram scanner. The confirmation screen keeps its
/// numeric-code action available while the popup is closed.
class TelegramQrCapture extends StatefulWidget {
  const TelegramQrCapture({
    required this.app,
    required this.onScanned,
    super.key,
  });

  final TelegramMiniApp app;
  final ValueChanged<String> onScanned;

  @override
  State<TelegramQrCapture> createState() => _TelegramQrCaptureState();
}

class _TelegramQrCaptureState extends State<TelegramQrCapture> {
  bool _failed = false;

  void _open() {
    final opened = widget.app.showQrScanner(context.l10n.qrScannerTitle, (
      code,
    ) {
      if (mounted) widget.onScanned(code);
    });
    if (mounted) setState(() => _failed = !opened);
  }

  @override
  void dispose() {
    widget.app.closeQrScanner();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        if (_failed)
          InlineNotice(
            message: l10n.qrScannerCameraError,
            tone: NoticeTone.error,
          ),
        FilledButton.tonalIcon(
          onPressed: _open,
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(l10n.qrScanOpen),
        ),
      ],
    );
  }
}
