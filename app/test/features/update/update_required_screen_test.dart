import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/client_update.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

class _FakeLauncher extends UrlLauncherPlatform
    with MockPlatformInterfaceMixin {
  final opened = <String>[];
  bool succeed = true;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return succeed;
  }
}

void main() {
  late FakeHttpAdapter server;
  late _FakeLauncher launcher;

  setUp(() {
    server = FakeHttpAdapter();
    launcher = _FakeLauncher();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
  });

  /// Starts the app in [locale] and makes a request the server rejects
  /// as coming from an outdated client.
  Future<ProviderContainer> rejectOutdatedClient(
    WidgetTester tester, {
    String locale = 'en',
    String? minVersion,
    bool signedIn = true,
  }) async {
    tester.platformDispatcher.localesTestValue = [Locale(locale)];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    server.replyProblem(426, 'client_update_required', minVersion: minVersion);

    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      secure: signedIn ? signedInStorage : const {},
    );
    await tester.runAsync(
      () => container
          .read(campusApiProvider)
          .university
          .listCities()
          .then<void>((_) {}, onError: (Object _) {}),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('an update-required answer opens the update screen', (
    tester,
  ) async {
    await rejectOutdatedClient(tester, minVersion: '1.2.0');

    expect(find.text('Update required'), findsOneWidget);
    expect(find.textContaining('version 1.2.0 or newer'), findsOneWidget);
    expect(find.text('Nothing here yet'), findsNothing);
  });

  testWidgets('is shown in Russian without the minimum version', (
    tester,
  ) async {
    await rejectOutdatedClient(tester, locale: 'ru');

    expect(find.text('Требуется обновление'), findsOneWidget);
    expect(find.text('Повторить проверку'), findsOneWidget);
    expect(
      find.text(
        'Эта версия приложения больше не поддерживается. Чтобы продолжить, '
        'установите новую версию.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('cannot be left', (tester) async {
    await rejectOutdatedClient(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Update required'), findsOneWidget);
  });

  testWidgets('opens the download page', (tester) async {
    await rejectOutdatedClient(tester);

    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();

    expect(launcher.opened, [testApiConfig.downloadUrl.toString()]);
  });

  testWidgets('tells when the download page cannot be opened', (tester) async {
    launcher.succeed = false;
    await rejectOutdatedClient(tester);

    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();

    expect(find.text("Couldn't open the download page."), findsOneWidget);
  });

  testWidgets('a fresh read-only check unlocks the normal sign-in route', (
    tester,
  ) async {
    final container = await rejectOutdatedClient(tester, signedIn: false);
    container.read(networkStatusProvider.notifier).unreachable();
    server.sent.clear();
    server.reply(200, {'items': <Object?>[]});

    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();

    expect(container.read(clientUpdateRequiredProvider), isNull);
    expect(find.text('Update required'), findsNothing);
    expect(find.byKey(const Key('sign-in-email')), findsOneWidget);
    expect(container.read(networkStatusProvider), isFalse);
    final request = server.sent.single;
    expect(request.method, 'GET');
    expect(request.path, '/api/v1/university/cities');
    expect(request.headers['X-Client-Platform'], testClientInfo.platform.value);
    expect(request.headers['X-Client-Version'], testClientInfo.version);
    expect(request.headers['Cache-Control'], 'no-cache, no-store');
    expect(request.headers, isNot(contains('Authorization')));
    expect(request.headers, isNot(contains('Idempotency-Key')));
  });

  testWidgets('shows why the check failed and keeps blocking each time', (
    tester,
  ) async {
    final container = await rejectOutdatedClient(
      tester,
      minVersion: '1.2.0',
      signedIn: false,
    );

    Future<void> checkAgain() async {
      server.sent.clear();
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsOneWidget);
      expect(
        server.sent.map((request) => '${request.method} ${request.path}'),
        ['GET /api/v1/university/cities'],
      );
    }

    server.replyProblem(426, 'client_update_required', minVersion: '1.3.0');
    await checkAgain();
    expect(find.textContaining('version 1.3.0 or newer'), findsOneWidget);
    expect(
      find.text('The server still requires a newer app version.'),
      findsOneWidget,
    );

    server.failConnection();
    await checkAgain();
    expect(find.textContaining("Can't reach the server."), findsOneWidget);

    server.replyProblem(401, 'unauthorized');
    await checkAgain();
    expect(
      find.text("Couldn't verify this version. Try again."),
      findsOneWidget,
    );

    server.reply(200, {'status': 'ok'});
    await checkAgain();
    expect(
      find.text("Couldn't verify this version. Try again."),
      findsOneWidget,
    );
    expect(container.read(clientUpdateRequiredProvider)?.minVersion, '1.3.0');
  });
}
