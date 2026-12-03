import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../domain/qr_document.dart';
import 'confirmation_privacy.dart';

/// Presents a signed meeting code with a payload-free accessible label.
class MeetingQrCode extends StatelessWidget {
  const MeetingQrCode({
    required this.document,
    this.size = 300,
    this.semanticsLabel,
    super.key,
  });

  final QrScanDocument document;
  final double size;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => ConfirmationQrSurface(
    value: document.encode(),
    size: size,
    label: semanticsLabel ?? context.l10n.qrConfirmationTitle,
  );
}

/// Scannable, high-contrast code with the quiet zone kept in both themes.
class ConfirmationQrSurface extends StatelessWidget {
  const ConfirmationQrSurface({
    required this.value,
    required this.label,
    this.size = 300,
    super.key,
  });

  final String value;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = math.min(size, constraints.maxWidth);
      return Center(
        child: Semantics(
          label: label,
          image: true,
          excludeSemantics: true,
          child: SizedBox.square(
            key: const Key('qr-code-image'),
            dimension: side,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(
                  CampusGeometry.largeControlRadius,
                ),
              ),
              child: PrivateConfirmation(
                placeholder: const Icon(
                  Icons.lock_outline,
                  color: Colors.black,
                ),
                child: QrImageView(
                  data: value,
                  padding: CampusSpace.page,
                  backgroundColor: Colors.white,
                  errorStateBuilder: (context, _) =>
                      const Icon(Icons.qr_code_2, color: Colors.black),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
