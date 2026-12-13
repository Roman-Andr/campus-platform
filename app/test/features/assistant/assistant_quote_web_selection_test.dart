import 'dart:ui' show PointerDeviceKind;

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/presentation/assistant_quote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('pointer selects text before explicit quote attachment', (
    tester,
  ) async {
    AssistantQuoteDraft? attached;
    const text = 'Choose part of this quoted passage';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                attached = await showDialog<AssistantQuoteDraft>(
                  context: context,
                  builder: (_) => const AssistantQuoteDialog(
                    conversationId: 'local-test-thread',
                    turnId: 'local-test-answer',
                    fragments: [
                      AssistantQuoteFragment(
                        ordinal: 0,
                        text: text,
                        digest: 'digest',
                      ),
                    ],
                  ),
                );
              },
              child: const Text('Try quote'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Try quote'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final fragment = find.byKey(const ValueKey(('quote-fragment', 0)));
    final attach = find.widgetWithText(FilledButton, 'Attach quote');
    expect(tester.widget<FilledButton>(attach).onPressed, isNull);
    final start = tester.getTopLeft(fragment) + const Offset(4, 9);
    await tester.dragFrom(
      start,
      const Offset(94, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(attached, isNull);
    expect(tester.widget<FilledButton>(attach).onPressed, isNotNull);
    await tester.tap(attach);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final selected = attached!;
    expect(selected.text, isNotEmpty);
    expect(selected.text.length, lessThan(text.length));
    expect(
      selected.text,
      String.fromCharCodes(
        text.runes
            .skip(selected.locator.start)
            .take(selected.locator.end - selected.locator.start),
      ),
    );
    expect(selected.locator.ordinal, 0);
    expect(selected.locator.digest, 'digest');
    expect(selected.locator.turnId, 'local-test-answer');
    expect(selected.conversationId, 'local-test-thread');
  });
}
