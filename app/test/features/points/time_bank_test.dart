import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/listings/presentation/components/service_points_fields.dart';
import 'package:campus/src/features/points/application/my_points.dart';
import 'package:campus/src/features/points/domain/points.dart';
import 'package:campus/src/features/points/presentation/points_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget localized(Widget body) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: body),
);

void main() {
  test('duration accepts whole half hours only', () {
    expect(parsePointsDuration(' 90 '), 90);
    expect(parsePointsDuration('30'), 30);
    for (final invalid in ['', '0', '45', '-30', '1.5', '0x1e', '2147483670']) {
      expect(parsePointsDuration(invalid), isNull);
    }
  });

  testWidgets('paid mode makes duration required and free mode clears errors', (
    tester,
  ) async {
    final form = GlobalKey<FormState>();
    final duration = TextEditingController();
    var paid = false;
    await tester.pumpWidget(
      localized(
        StatefulBuilder(
          builder: (context, setState) => Form(
            key: form,
            child: ServicePointsFields(
              paid: paid,
              duration: duration,
              onChanged: (value) => setState(() => paid = value),
            ),
          ),
        ),
      ),
    );
    final mode = find.byKey(const Key('service-points-mode'));
    final field = find.byKey(const Key('service-points-duration'));
    expect(field, findsNothing);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('For points').last);
    await tester.pumpAndSettle();
    expect(form.currentState!.validate(), false);
    await tester.enterText(field, '60');
    expect(form.currentState!.validate(), true);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Free').last);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(form.currentState!.validate(), true);
    await tester.pumpWidget(const SizedBox.shrink());
    duration.dispose();
  });

  testWidgets('profile opens the private journal and loads its next page', (
    tester,
  ) async {
    final date = DateTime.utc(2026, 12, 4);
    const balance = PointsBalance(balance: 3, reserved: 0.5, available: 2.5);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myPointsProvider.overrideWith((ref) async => balance),
          myPointOperationsProvider(null).overrideWith(
            (ref) async => PagePointsOperationOutput(
              items: [
                PointsOperationOutput(
                  id: 'reserve',
                  createdAt: date,
                  kind: OperationKind.reserve,
                  interactionId: 'lesson',
                  balanceDelta: 0,
                  reservedDelta: 1,
                ),
              ],
              nextPage: 'next',
            ),
          ),
          myPointOperationsProvider('next').overrideWith(
            (ref) async => PagePointsOperationOutput(
              items: [
                PointsOperationOutput(
                  id: 'start',
                  createdAt: date,
                  kind: OperationKind.start,
                  interactionId: null,
                  balanceDelta: 6,
                  reservedDelta: 0,
                ),
              ],
              nextPage: null,
            ),
          ),
        ],
        child: localized(const ProfilePointsTile(balance: balance)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Available · 2.5 points'), findsOneWidget);
    await tester.tap(find.text('Time bank'));
    await tester.pumpAndSettle();
    expect(find.text('Points reserved'), findsOneWidget);
    expect(find.text('+0.5'), findsOneWidget);
    await tester.tap(find.text('Load more operations'));
    await tester.pumpAndSettle();
    expect(find.text('Starting balance'), findsOneWidget);
    expect(find.text('Points reserved'), findsOneWidget);
    expect(find.text('Load more operations'), findsNothing);
  });
}
