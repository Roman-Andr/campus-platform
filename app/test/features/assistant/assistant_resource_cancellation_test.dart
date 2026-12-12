import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/assistant/presentation/assistant_action_view.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('previews the slots and opens owned bookings for cancellation', (
    tester,
  ) async {
    final card = AssistantActionCard.fromJson({
      'id': 'action-1',
      'operation': 'cancel_resource_booking',
      'label': 'Cancel this resource booking',
      'consequence': 'All slots in this booking will be released.',
      'target_id': 'booking-1',
      'target_label': 'Meeting room',
      'parameters': {
        'starts_at': '2026-12-19T19:00:00+03:00',
        'timezone': 'Europe/Moscow',
        'slot_count': 2,
      },
      'state': 'proposed',
      'expires_at': '2099-12-03T10:10:00Z',
    });
    var confirmed = false;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: AssistantActionView(
              card: card,
              onConfirm: () => confirmed = true,
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.myResourceBookings,
          builder: (_, _) => const Scaffold(body: Text('My resource bookings')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cancel this resource booking'), findsOneWidget);
    expect(
      find.text('All slots in this booking will be released.'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-12-19T19:00:00+03:00'), findsOneWidget);
    expect(find.textContaining('Europe/Moscow'), findsOneWidget);
    expect(confirmed, isFalse);
    await tester.tap(find.text('Confirm'));
    expect(confirmed, isTrue);
    await tester.tap(find.text('Meeting room'));
    await tester.pumpAndSettle();
    expect(find.text('My resource bookings'), findsOneWidget);
  });
}
