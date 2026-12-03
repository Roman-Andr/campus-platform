import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/auth_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/data_exports/application/download_url.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const _root = '/api/v1/me/data-exports';
const _download = '$_root/export-id/download';

Map<String, Object?> _export(String status, {String? expiresAt}) => {
  'id': 'export-id',
  'status': status,
  'created_at': '2026-12-03T12:00:00Z',
  'expires_at': expiresAt,
};

void main() {
  test('download URLs preserve the signature and require an HTTP(S) host', () {
    const signed = 'https://storage.example/campus.json?X-Amz-Signature=a%2Bb';
    expect(dataExportDownloadUrl(signed).toString(), signed);
    expect(dataExportDownloadUrl('file:///tmp/campus.json'), isNull);
    expect(dataExportDownloadUrl('https:///campus.json'), isNull);
    expect(
      dataExportDownloadUrl('https://user@storage.example/archive'),
      isNull,
    );
  });

  testWidgets('settings exports can be requested, refreshed and downloaded', (
    tester,
  ) async {
    String? status;
    var offline = true;
    final adapter = FakeHttpAdapter()
      ..route((request) {
        if (request.path == _root) {
          if (request.method == 'POST') {
            status = 'pending';
            if (offline) {
              throw DioException.connectionError(
                requestOptions: request,
                reason: 'Connection lost after the request',
              );
            }
            return jsonBody(202, _export('pending'));
          }
          return jsonBody(200, {
            'items': [
              if (status case final current?)
                _export(
                  current,
                  expiresAt: current == 'ready' ? '2026-12-10T12:00:00Z' : null,
                ),
            ],
            'next_page': null,
          });
        }
        if (request.path == _download) {
          return jsonBody(200, {'url': 'javascript:alert(1)'});
        }
        return jsonBody(200, tokensJson(1));
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();

    final settingsLink = find.text('Export my data');
    await tester.ensureVisible(settingsLink);
    await tester.tap(settingsLink);
    await tester.pumpAndSettle();
    expect(find.text('You have no export requests yet.'), findsOneWidget);

    await tester.tap(find.text('Request export'));
    await tester.pumpAndSettle();
    offline = false;
    await tester.tap(find.text('Request export'));
    await tester.pumpAndSettle();
    expect(find.text('Preparing your archive'), findsOneWidget);
    final keys = adapter.sent
        .where((request) => request.path == _root && request.method == 'POST')
        .map((request) => request.headers[idempotencyKeyHeader])
        .toList();
    expect(keys.length, greaterThan(1));
    expect(keys.toSet(), hasLength(1));
    expect(keys.first, isA<String>());

    status = 'ready';
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Available until'), findsOneWidget);

    await tester.tap(find.text('Download JSON'));
    await tester.pumpAndSettle();
    expect(adapter.sent.any((request) => request.path == _download), isTrue);
    expect(
      find.text('Could not open the download link. Try again.'),
      findsOneWidget,
    );

    status = 'expired';
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(find.text('Archive expired'), findsOneWidget);
    expect(find.text('Download JSON'), findsNothing);
  });

  testWidgets('a blocked account can open the same export page in Russian', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter(me: null)
      ..route((request) {
        if (request.path == _root) {
          return jsonBody(200, {
            'items': [_export('pending')],
            'next_page': null,
          });
        }
        if (request.path == mePath) {
          return problemBody(
            403,
            'account_blocked',
            extra: {'detail': 'Blocked'},
          );
        }
        return jsonBody(200, {
          ...tokensJson(1),
          'account_block': {
            'decision_id': '01ac0dec-7094-75ac-b7c0-a9892706fc2e',
            'reason': 'Blocked',
            'ends_at': null,
          },
        });
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.russian),
      ),
      adapter: adapter,
      secure: const {},
    );
    final signIn = container
        .read(authServiceProvider)
        .signIn(email: 'test@example.com', code: '123456');
    await tester.pumpAndSettle();
    await signIn;
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    final exportLink = find.text('Выгрузить мои данные');
    await tester.ensureVisible(exportLink);
    await tester.tap(exportLink);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.blockedDataExports);
    expect(find.text('Готовим архив'), findsOneWidget);

    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
  });
}
