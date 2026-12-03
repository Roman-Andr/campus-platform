import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/account_deletion/presentation/account_deletion_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  testWidgets('confirms deletion and displays each obligation on refusal', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter();
    adapter.replyProblem(
      409,
      'account_deletion_obligations',
      errors: [
        {'code': 'issued_loan', 'detail': 'Physics book'},
        {'code': 'paid_purchase', 'detail': 'Cooking supplies'},
        {'code': 'open_dispute', 'detail': 'Desk'},
      ],
    );
    await _pump(tester, adapter, const AccountDeletionScreen());
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await tester.pumpAndSettle();
    expect(adapter.sent, isEmpty);

    await tester.tap(find.text('Schedule deletion'));
    await tester.pumpAndSettle();
    expect(adapter.sent.single.method, 'POST');
    expect(find.textContaining('Physics book'), findsOneWidget);
    expect(find.textContaining('Cooking supplies'), findsOneWidget);
    expect(find.textContaining('Desk'), findsOneWidget);
  });

  testWidgets('shows the date after a request and lets the user cancel', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _scheduled)
      ..reply(200, {'scheduled_at': null, 'postponed': false});
    await _pump(tester, adapter, const AccountDeletionScreen());
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedule deletion'));
    await tester.pumpAndSettle();
    expect(find.textContaining('February 5, 2027'), findsOneWidget);

    await tester.tap(find.text('Cancel deletion'));
    await tester.pumpAndSettle();
    expect(adapter.sent.map((request) => request.method), ['POST', 'DELETE']);
    expect(find.text('Cancel deletion'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Delete account'), findsOneWidget);
  });

  testWidgets('shell banner shows a postponed request in Russian', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter(
      accountDeletionStatus: {..._scheduled, 'postponed': true},
    );
    await _pump(
      tester,
      adapter,
      const Scaffold(body: AccountDeletionBanner()),
      locale: const Locale('ru'),
    );
    expect(find.textContaining('отложено до выполнения'), findsOneWidget);
    expect(find.text('Отменить удаление'), findsOneWidget);
  });
}

const _scheduled = {'scheduled_at': '2027-02-05T12:00:00Z', 'postponed': false};

Future<void> _pump(
  WidgetTester tester,
  FakeHttpAdapter adapter,
  Widget home, {
  Locale locale = const Locale('en'),
}) async {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(dio.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStatusProvider.overrideWithBuild(
          (_, _) => AuthenticationStatus.authenticated,
        ),
        campusApiProvider.overrideWithValue(CampusApi(dio)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
