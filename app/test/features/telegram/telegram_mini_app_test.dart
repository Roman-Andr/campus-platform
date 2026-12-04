import 'dart:async';
import 'dart:convert';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/auth/auth_service.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/telegram/telegram_mini_app.dart';
import 'package:campus/src/features/qr/presentation/confirmation_code_screen.dart';
import 'package:campus/src/features/qr/presentation/qr_scanner_screen.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../qr/fixtures.dart';
import '../qr/qr_widget_test.dart' show qrServer;

const _telegramSignIn = '/api/v1/auth/web/telegram/sign-in';
const _webRefresh = '/api/v1/auth/web/refresh';
const _webSignIn = '/api/v1/auth/web/sign-in';

class FakeTelegram extends TelegramMiniApp {
  FakeTelegram({this.canScanQr = true, this.startParameter});

  @override
  final String? startParameter;

  @override
  final bool canScanQr;

  @override
  final initData = 'fixture-signed-telegram-launch';

  @override
  bool isDark = false;

  VoidCallback? back;
  ValueChanged<String>? scanner;
  bool didBecomeReady = false;
  bool scannerAvailable = true;

  void changeTheme() {
    isDark = !isDark;
    notifyListeners();
  }

  @override
  void ready() => didBecomeReady = true;

  @override
  void setBackButton(VoidCallback? onBack) => back = onBack;

  @override
  bool showQrScanner(String title, ValueChanged<String> onCode) {
    if (!scannerAvailable) return false;
    scanner = onCode;
    return true;
  }

  @override
  void closeQrScanner() => scanner = null;
}

Map<String, Object?> _cookieTokens() {
  final payload = base64Url.encode(
    utf8.encode('{"sid":"telegram-web-session"}'),
  );
  return tokensJson(1)
    ..remove('refresh_token')
    ..['access_token'] = 'header.$payload.signature';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHttpAdapter server;
  late FakeTelegram telegram;

  setUp(() {
    server = FakeHttpAdapter();
    telegram = FakeTelegram();
  });

  ProviderContainer browser() {
    final container = ProviderContainer(
      overrides: apiOverrides(
        adapter: server,
        secure: signedInStorage,
        overrides: [
          authStorageProvider.overrideWith(
            (ref) => AuthStorage(const FlutterSecureStorage(), isWeb: true),
          ),
          telegramMiniAppProvider.overrideWithValue(telegram),
        ],
      ),
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'first launch offers a link and submits it with the email code',
    () async {
      server.route(
        (request) => switch (request.path) {
          _telegramSignIn => problemBody(404, 'telegram_account_unlinked'),
          _webSignIn => jsonBody(200, _cookieTokens()),
          _ => throw StateError('Unexpected path'),
        },
      );
      final container = browser();
      expect(
        await container.read(authStatusProvider.future),
        AuthenticationStatus.unauthenticated,
      );
      expect(container.read(telegramLinkOfferProvider), isTrue);
      await container
          .read(authServiceProvider)
          .signIn(
            email: 'student@university.example',
            code: '123456',
            linkTelegram: true,
          );
      final request = server.sent.last;
      expect(request.path, _webSignIn);
      expect(request.json['telegram_init_data'], telegram.initData);
      expect(request.json['code'], '123456');
      expect(container.read(telegramLinkOfferProvider), isFalse);
    },
  );

  test('a linked launch opens a cookie session without an OTP', () async {
    server.route((request) {
      expect(request.path, _telegramSignIn);
      expect(request.extra['withCredentials'], isTrue);
      expect(request.headers['Idempotency-Key'], isNotNull);
      return jsonBody(200, _cookieTokens());
    });
    final container = browser();
    expect(
      await container.read(authStatusProvider.future),
      AuthenticationStatus.authenticated,
    );
    expect(server.sent.single.json['init_data'], telegram.initData);
    expect(container.read(telegramLinkOfferProvider), isFalse);
  });

  test('a reload scopes cookie recovery to the signed launch', () async {
    server.route(
      (request) => switch (request.path) {
        _telegramSignIn => problemBody(409, 'telegram_launch_replayed'),
        _webRefresh => jsonBody(200, _cookieTokens()),
        _ => throw StateError('Unexpected path'),
      },
    );
    final container = browser();
    expect(
      await container.read(authStatusProvider.future),
      AuthenticationStatus.authenticated,
    );
    expect(server.sent.last.json['telegram_init_data'], telegram.initData);
  });

  testWidgets('offers Telegram linking on the email code screen', (
    tester,
  ) async {
    server.route(
      (request) => switch (request.path) {
        _telegramSignIn => problemBody(404, 'telegram_account_unlinked'),
        '/api/v1/auth/sign-in-codes' => jsonBody(202, null),
        _ => throw StateError('Unexpected path'),
      },
    );
    final container = browser();
    await tester.runAsync(() => container.read(authStatusProvider.future));
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const CampusApp()),
    );
    await tester.pumpAndSettle();
    const email = Key('sign-in-email');
    final getCode = find.byKey(const Key('sign-in-get-code'));
    await tester.enterText(find.byKey(email), 'student@university.example');
    await tester.ensureVisible(getCode);
    await tester.tap(getCode);
    await tester.pumpAndSettle();

    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Telegram sets theme, compact layout and Back navigation', (
    tester,
  ) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      overrides: [telegramMiniAppProvider.overrideWithValue(telegram)],
    );
    expect(telegram.didBecomeReady, isTrue);
    expect(telegram.back, isNull);
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();
    expect(telegram.back, isNotNull);
    final page = tester.element(find.byType(Scaffold).last);
    expect(MediaQuery.sizeOf(page).width, lessThan(600));
    expect(Theme.of(page).brightness, Brightness.light);
    telegram.changeTheme();
    await tester.pumpAndSettle();
    expect(Theme.of(page).brightness, Brightness.dark);
    telegram.back!();
    await tester.pumpAndSettle();
    expect(telegram.back, isNull);
  });

  testWidgets('Telegram QR submits the normal meeting confirmation', (
    tester,
  ) async {
    final now = DateTime.utc(2027, 1, 15, 12);
    final document = await tester.runAsync(
      () => qrSignedDocument(issuedAt: now),
    );
    final server = qrServer(
      serverNow: () => now,
      participation: qrParticipationJson,
    );
    await withClock(Clock.fixed(now), () async {
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [telegramMiniAppProvider.overrideWithValue(telegram)],
      );
      unawaited(
        container
            .read(appRouterProvider)
            .push(qrScanPath(qrListingId, qrInteractionId)),
      );
      await tester.pumpAndSettle();

      final l10n = tester.element(find.byType(QrScannerScreen)).l10n;
      final scan = find.text(l10n.qrScanOpen);
      expect(find.text(l10n.confirmationCodeEnter), findsOneWidget);
      await tester.tap(scan);
      telegram.scanner!(document!.encode());
      await tester.pumpAndSettle();

      expect(
        server.sent.where(
          (request) => request.method == 'POST' && request.path.endsWith('/qr'),
        ),
        hasLength(1),
      );
    });
  });

  testWidgets('Telegram without a scanner uses the shared code route', (
    tester,
  ) async {
    telegram = FakeTelegram(canScanQr: false);
    final server = qrServer(
      serverNow: () => DateTime.utc(2027),
      participation: qrParticipationJson,
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      overrides: [telegramMiniAppProvider.overrideWithValue(telegram)],
    );
    unawaited(
      container
          .read(appRouterProvider)
          .push(qrScanPath(qrListingId, qrInteractionId)),
    );
    await tester.pumpAndSettle();

    final codeScreen = find.byType(ConfirmationCodeScreen);
    expect(codeScreen, findsOneWidget);
    final l10n = tester.element(codeScreen).l10n;
    expect(find.text(l10n.qrScanOpen), findsNothing);
  });

  testWidgets('Telegram QR failure keeps the existing code entry', (
    tester,
  ) async {
    final server = qrServer(
      serverNow: () => DateTime.utc(2027),
      participation: qrParticipationJson,
    );
    telegram.scannerAvailable = false;
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      overrides: [telegramMiniAppProvider.overrideWithValue(telegram)],
    );
    unawaited(
      container
          .read(appRouterProvider)
          .push(qrScanPath(qrListingId, qrInteractionId)),
    );
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(QrScannerScreen)).l10n;
    await tester.tap(find.text(l10n.qrScanOpen));
    await tester.pumpAndSettle();
    expect(find.text(l10n.qrScannerCameraError), findsOneWidget);
    await tester.tap(find.text(l10n.confirmationCodeEnter));
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmationCodeScreen), findsOneWidget);
  });
}
