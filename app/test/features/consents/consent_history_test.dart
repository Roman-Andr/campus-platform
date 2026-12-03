import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const historyPath = '/api/v1/me/consents/history';
const historyKey = Key('consent-history');
const decidedAt = '2026-11-19T14:35:00Z';

Map<String, Object?> decision(
  String kind,
  int version, {
  bool accepted = true,
}) => {
  'kind': kind,
  'version': version,
  'accepted': accepted,
  'decided_at': decidedAt,
};

void main() {
  testWidgets('history loads and retries independently of the documents', (
    tester,
  ) async {
    final adapter = _DelayedHistory();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    container.read(appRouterProvider).go(AppRoutes.consents);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Current documents'), findsOneWidget);
    expect(find.text('Community rules'), findsOneWidget);
    final loading = find.descendant(
      of: find.byKey(historyKey),
      matching: find.byType(LinearProgressIndicator),
    );
    expect(
      tester.widget<LinearProgressIndicator>(loading).semanticsLabel,
      'Loading consent history',
    );

    adapter.first.complete(problemBody(500, 'internal_error'));
    await tester.pumpAndSettle();
    final retry = find.descendant(
      of: find.byKey(historyKey),
      matching: find.text('Try again'),
    );
    expect(find.text('Community rules'), findsOneWidget);
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('No consent decisions yet'), findsOneWidget);
    expect(
      adapter.sent.where((r) => r.path == '/api/v1/documents'),
      hasLength(1),
    );
    expect(adapter.historyCalls, 2);
    expect(tester.takeException(), isNull);
  });

  for (final language in [AppLanguage.russian, AppLanguage.english]) {
    testWidgets(
      'history is readable and paginates at 320 and 200% in $language',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 700);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final adapter = FakeHttpAdapter(consentHistory: null);
        var nextAttempts = 0;
        adapter.route((options) {
          if (options.path.endsWith('/token/refresh')) {
            return jsonBody(200, tokensJson(1));
          }
          if (options.path != historyPath) return problemBody(404, 'not_found');
          if (options.queryParameters['cursor'] == null) {
            return jsonBody(200, {
              'items': [
                decision('cross_border_transfer', 2, accepted: false),
                decision('personal_data_processing', 3),
              ],
              'next_page': 'older',
            });
          }
          if (++nextAttempts == 1) return problemBody(500, 'internal_error');
          return jsonBody(200, {
            'items': [decision('cross_border_transfer', 1)],
            'next_page': null,
          });
        });
        final container = await tester.pumpCampusApp(
          InMemorySettingsRepository(AppSettings(language: language)),
          adapter: adapter,
        );
        container.read(appRouterProvider).go(AppRoutes.consents);
        await tester.pumpAndSettle();
        Finder inHistory(String label) => find.descendant(
          of: find.byKey(historyKey),
          matching: find.text(label),
        );
        final ru = language == AppLanguage.russian;
        final section = inHistory(ru ? 'История согласий' : 'Consent history');
        final revoked = inHistory(ru ? 'Отозвано' : 'Revoked');
        final accepted = inHistory(ru ? 'Принято' : 'Accepted');
        final longTitle = inHistory(
          ru
              ? 'Согласие на обработку персональных данных'
              : 'Personal data processing consent',
        );
        final time = DateFormat.yMd(ru ? 'ru' : 'en')
            .add_Hm()
            .format(DateTime.parse(decidedAt).toLocal());
        expect(section, findsOneWidget);
        expect(revoked, findsOneWidget);
        expect(accepted, findsOneWidget);
        expect(inHistory(ru ? 'Версия 2' : 'Version 2'), findsOneWidget);
        expect(inHistory(time), findsNWidgets(2));
        await tester.ensureVisible(longTitle);
        expect(tester.getRect(longTitle).right, lessThanOrEqualTo(320));
        final more = inHistory(ru ? 'Загрузить ещё' : 'Load more');
        await tester.ensureVisible(more);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(revoked, findsOneWidget);
        expect(longTitle, findsOneWidget);
        final retry = inHistory(ru ? 'Повторить' : 'Try again');
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(inHistory(ru ? 'Версия 1' : 'Version 1'), findsOneWidget);
        expect(accepted, findsNWidgets(2));
        expect(more, findsNothing);
        expect(
          adapter.sent
              .where((r) => r.path == historyPath)
              .map((r) => r.query['cursor']),
          [null, 'older', 'older'],
        );
        expect(
          adapter.sent.where((r) => r.path == '/api/v1/documents'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _DelayedHistory extends FakeHttpAdapter {
  final first = Completer<ResponseBody>();
  var historyCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == historyPath && ++historyCalls == 1) return first.future;
    return super.fetch(options, requestStream, cancelFuture);
  }
}
