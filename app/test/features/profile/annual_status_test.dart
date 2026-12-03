import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const _emails = '/api/v1/me/emails';
const _status = '$_emails/annual-status';
const _corporate = 'student@university.example';
const _backup = 'backup@personal.example';
const _confirmation = {
  'deadline': '2026-10-31T19:00:00Z',
  'timezone': 'Asia/Yekaterinburg',
};

void main() {
  test('confirmation preserves the server instant and city zone', () {
    final profile = UserOutput.fromJson({
      ...userJson,
      ...filledProfileJson,
      'annual_status_confirmation': _confirmation,
    });
    final confirmation =
        profile.annualStatusConfirmation as AnnualStatusConfirmation;
    expect(confirmation.deadline, DateTime.utc(2026, 10, 31, 19));
    expect(confirmation.timezone, 'Asia/Yekaterinburg');
  });

  for (final (language, date, success) in [
    ('en', 'October 31, 2026', 'Your status is confirmed.'),
    ('ru', '31 октября 2026', 'Статус подтверждён.'),
  ]) {
    testWidgets('$language annual status follows server state', (tester) async {
      tester.platformDispatcher.localesTestValue = [Locale(language)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final server = FakeHttpAdapter(
        me: {
          ...userJson,
          ...filledProfileJson,
          'annual_status_confirmation': _confirmation,
        },
      );
      server.route((options) {
        final request = SentRequest(options);
        switch (options.path) {
          case '/api/v1/auth/token/refresh':
            return jsonBody(200, tokensJson(1));
          case _emails:
            return jsonBody(200, [
              {
                'id': 'corporate',
                'email': _corporate,
                'kind': 'corporate',
                'verified_at': '2025-02-01T00:00:00Z',
              },
              {
                'id': 'backup',
                'email': _backup,
                'kind': 'backup',
                'verified_at': '2025-02-01T00:00:00Z',
              },
            ]);
          case '$_status/codes':
            expect(request.json, {'email': _corporate});
            return jsonBody(202, null);
          case _status:
            expect(request.json, {'email': _corporate, 'code': '123456'});
            server.me = {
              ...userJson,
              ...filledProfileJson,
              'annual_status_confirmation': null,
            };
            return jsonBody(204, null);
          default:
            throw StateError('Unexpected request to ${options.path}');
        }
      });
      await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);

      final banner = find.byKey(const Key('annual-status-open'));
      expect(banner, findsOneWidget);
      expect(find.textContaining(date), findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.text(_backup), findsNothing);
      await tester.tap(find.text(_corporate));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('annual-status-code')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('annual-status-confirm')));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(find.text(success), findsOneWidget);
      expect(
        server.sent.where((request) => request.path == _status),
        hasLength(1),
      );
    });
  }
}
