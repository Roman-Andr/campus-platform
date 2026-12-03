import 'package:campus/src/features/qr/presentation/confirmation_code_field.dart';
import 'package:campus/src/features/qr/presentation/confirmation_privacy.dart';
import 'package:campus/src/features/qr/presentation/meeting_qr_code.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets(
    'confirmation surfaces exclude credentials from semantics and diagnostics',
    (tester) async {
      const secretQr = 'synthetic-opaque-confirmation';
      const secretDigits = '615349';
      final semantics = tester.ensureSemantics();
      final controller = PrivateCodeController()..text = secretDigits;
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      const surface = Key('private-surfaces');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Semantics(
              key: surface,
              container: true,
              child: Column(
                children: [
                  const ConfirmationQrSurface(
                    value: secretQr,
                    label: 'Sample QR label',
                    size: 120,
                  ),
                  const ConfirmationCodeDigits(
                    digits: secretDigits,
                    label: 'Sample digits label',
                  ),
                  ConfirmationCodeField(
                    controller: controller,
                    focusNode: focus,
                    readOnly: false,
                    label: 'Sample entry label',
                    onChanged: (_) {},
                    onSubmitted: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      try {
        final finder = find.byKey(surface);
        final readings = tester.getSemantics(finder).toStringDeep();
        final widgets = tester.element(finder).toStringDeep();
        final rendering = tester.renderObject(finder).toStringDeep();
        for (final value in [secretQr, secretDigits]) {
          expect(readings.contains(value), isFalse);
          expect(widgets.contains(value), isFalse);
          expect(rendering.contains(value), isFalse);
        }
        expect(readings, contains('Sample QR label'));
        expect(readings, contains('Sample digits label'));
        expect(readings, contains('Sample entry label'));
        expect(find.byType(QrImageView), findsOneWidget);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(find.byType(QrImageView), findsNothing);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        semantics.dispose();
      }
    },
  );
}
