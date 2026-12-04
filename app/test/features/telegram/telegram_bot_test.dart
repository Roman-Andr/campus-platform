import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/profile/presentation/telegram_bot_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const _botPath = '/api/v1/me/telegram-bot';

void main() {
  test('only inbox UUIDs can be selected by the Mini App launch parameter', () {
    const id = '01890a5d-ac96-774b-bcce-b302099a8061';
    expect(
      telegramNotificationLocation('start_param=n_$id&hash=fixture'),
      '/notifications?open=$id',
    );
    expect(telegramNotificationLocation('start_param=n_%2Fsettings'), isNull);
    expect(telegramNotificationLocation('start_param=%'), isNull);
    expect(telegramNotificationLocation(''), isNull);
  });

  testWidgets('profile links, confirms and disconnects the bot', (
    tester,
  ) async {
    var linked = false;
    final server = FakeHttpAdapter(telegramBot: null)
      ..route((request) {
        switch (request.path) {
          case '/api/v1/auth/token/refresh':
            return jsonBody(200, tokensJson(1));
          case _botPath when request.method == 'GET':
            return jsonBody(200, {
              'enabled': true,
              'linked': linked,
              'consent_allowed': true,
              'confirmation_pending': false,
            });
          case '$_botPath/link':
            return jsonBody(200, {
              'url': 'https://t.me/campus_fixture_bot?start=fixture',
            });
          case '$_botPath/confirm':
            linked = true;
            return jsonBody(204, null);
          case _botPath when request.method == 'DELETE':
            linked = false;
            return jsonBody(204, null);
          default:
            return problemBody(404, 'not_found');
        }
      });
    final container = ProviderContainer(
      overrides: apiOverrides(adapter: server, secure: signedInStorage),
    );
    addTearDown(container.dispose);
    await container.read(authStatusProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: TelegramBotTile(userId: 'student')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byType(TelegramBotTile);
    final l10n = tester.element(tile).l10n;
    final connect = find.text(l10n.telegramBotConnect);
    await tester.ensureVisible(connect);
    await tester.tap(connect);
    await tester.pumpAndSettle();
    expect(find.text(l10n.telegramBotOpen), findsOneWidget);

    final code = find.descendant(of: tile, matching: find.byType(TextField));
    await tester.ensureVisible(code);
    await tester.enterText(code, 'fixture-confirmation');
    await tester.pump();
    final confirm = find.text(l10n.telegramBotConfirm);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text(l10n.telegramBotConnected), findsOneWidget);
    final confirmation = server.sent.singleWhere(
      (request) => request.path == '$_botPath/confirm',
    );
    expect(confirmation.json['code'], 'fixture-confirmation');
    expect(confirmation.headers['Idempotency-Key'], isNotNull);

    final disconnect = find.text(l10n.telegramBotDisconnect);
    await tester.ensureVisible(disconnect);
    await tester.tap(disconnect);
    await tester.pumpAndSettle();
    expect(find.text(l10n.telegramBotDisconnected), findsOneWidget);
    expect(linked, isFalse);
  });
}
