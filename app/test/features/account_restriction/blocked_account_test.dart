import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/account_restriction.dart';
import 'package:campus/src/core/auth/auth_service.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/account_restriction/presentation/blocked_account_screen.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const _reason = 'Synthetic moderation reason';
const _end = '2024-01-03T10:04:00Z';
const _decision = '01ac0dec-7094-75ac-b7c0-a9892706fc2e';
const _block = {'decision_id': _decision, 'reason': _reason, 'ends_at': _end};
const _refresh = '/api/v1/auth/token/refresh';
const _signIn = '/api/v1/auth/sign-in';
const _signOut = '/api/v1/auth/sign-out';
const _deletion = '/api/v1/me/account-deletion';
const _exports = '/api/v1/me/data-exports';

class _Server {
  _Server({FakeHttpAdapter? transport})
    : adapter = transport ?? FakeHttpAdapter(me: null) {
    adapter.route((request) {
      switch (request.path) {
        case _signIn:
          revoked = false;
          return jsonBody(200, _tokens(2));
        case _refresh:
          if (revoked && confirmRevocation) {
            if (offline) _noNetwork(request);
            return problemBody(
              403,
              'account_blocked',
              extra: {'detail': _reason, 'available_at': _end},
            );
          }
          if (revoked) return problemBody(401, 'refresh_token_invalid');
          if (offline) _noNetwork(request);
          return jsonBody(200, _tokens(1));
        case mePath:
          if (revoked && confirmRevocation) {
            return problemBody(401, 'unauthorized');
          }
          if (offline) _noNetwork(request);
          if (revoked) return problemBody(401, 'unauthorized');
          if (blocked) {
            return problemBody(
              403,
              'account_blocked',
              extra: {'detail': _reason, 'available_at': _end},
            );
          }
          return jsonBody(200, _profile);
        case _deletion:
          if (blocked && request.method == 'POST') {
            if (dropDeletion) _noNetwork(request);
            return jsonBody(200, {
              'scheduled_at': '2027-02-05T12:00:00Z',
              'postponed': false,
            });
          }
          return problemBody(404, 'not_found');
        case _exports:
          return jsonBody(200, {'items': <Object?>[], 'next_page': null});
        case _signOut:
          if (dropSignOut) {
            dropSignOut = false;
            _noNetwork(request);
          }
          return jsonBody(204);
        default:
          return problemBody(404, 'not_found');
      }
    });
  }

  final FakeHttpAdapter adapter;
  bool revoked = false;
  bool confirmRevocation = false;
  bool blocked = false;
  bool offline = false;
  bool dropSignOut = false;
  bool dropDeletion = false;

  static final _profile = {
    ...userJson,
    ...filledProfileJson,
    'city_timezone': 'Europe/Minsk',
  };

  Map<String, Object?> _tokens(int number) => {
    ...tokensJson(number),
    'user': _profile,
    'account_block': blocked ? _block : null,
  };

  Never _noNetwork(RequestOptions request) =>
      throw DioException.connectionError(
        requestOptions: request,
        reason: 'Synthetic transport failure',
      );
}

class _DelayedProfile extends FakeHttpAdapter {
  _DelayedProfile() : super(me: null);

  Completer<ResponseBody>? nextProfile;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final pending = nextProfile;
    if (options.method == 'GET' && options.path == mePath && pending != null) {
      nextProfile = null;
      return pending.future;
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

Future<void> _login(WidgetTester tester, ProviderContainer container) async {
  final signingIn = container
      .read(authServiceProvider)
      .signIn(email: 'test@example.com', code: '123456');
  await tester.pumpAndSettle();
  await signingIn;
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('blocked account can retry a lost deletion request', (
    tester,
  ) async {
    final server = _Server()
      ..blocked = true
      ..dropDeletion = true;
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: server.adapter,
      secure: const {},
    );
    await _login(tester, container);

    final entry = find.widgetWithText(OutlinedButton, 'Delete account');
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(
      container.read(appRouterProvider).state.matchedLocation,
      AppRoutes.blockedAccountDeletion,
    );
    final request = find.widgetWithText(FilledButton, 'Delete account');
    await tester.ensureVisible(request);
    Future<void> requestDeletion() async {
      await tester.tap(request);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Schedule deletion'));
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    await requestDeletion();
    expect(find.textContaining('connection'), findsWidgets);
    server.dropDeletion = false;
    await requestDeletion();
    expect(find.text('Cancel deletion'), findsOneWidget);
    final keys = server.adapter.sent
        .where((r) => r.path == _deletion && r.method == 'POST')
        .map((r) => r.headers[idempotencyKeyHeader])
        .toList();
    expect(keys.length, greaterThan(1));
    expect(keys.toSet(), hasLength(1));
    expect(keys.first, isA<String>());
  });

  testWidgets('blocked sign-in protects deep links, back and a pushed route', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final server = _Server()..blocked = true;
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.russian),
      ),
      adapter: server.adapter,
      secure: const {},
    );
    final router = container.read(appRouterProvider);
    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    await _login(tester, container);

    expect(find.text('Аккаунт заблокирован'), findsOneWidget);
    expect(find.text(_reason), findsOneWidget);
    expect(find.textContaining('13:04'), findsOneWidget);
    expect(find.textContaining('UTC+3'), findsOneWidget);

    router.go(AppRoutes.profileEdit);
    await tester.pumpAndSettle();
    unawaited(router.push(AppRoutes.notifications));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    expect(tester.takeException(), isNull);

    final signOut = find.widgetWithText(OutlinedButton, 'Выйти из аккаунта');
    await tester.ensureVisible(signOut);
    expect(signOut.hitTestable(), findsOneWidget);
    server.dropSignOut = true;
    await tester.tap(signOut);
    // The first transport failure waits for the automatic idempotent retry.
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final requests = server.adapter.sent.where((r) => r.path == _signOut);
    expect(requests, hasLength(2));
    final key = requests.first.headers[idempotencyKeyHeader];
    expect(key, isA<String>());
    expect(requests.last.headers[idempotencyKeyHeader], key);
    expect(container.read(accountRestrictionProvider), isNull);
    expect(router.state.matchedLocation, AppRoutes.signIn);
  });

  testWidgets('an active 403 replaces the stack and needs a server recheck', (
    tester,
  ) async {
    final server = _Server();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();

    server.blocked = true;
    final check = container.read(campusApiProvider).profile.getMe();
    final denied = expectLater(check, throwsA(isA<DioException>()));
    await tester.pumpAndSettle();
    await denied;
    expect(find.byType(BlockedAccountScreen), findsOneWidget);
    expect(router.canPop(), isFalse);
    expect(find.textContaining('13:04'), findsOneWidget);

    server.offline = true;
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(
      find.textContaining('Could not check account status'),
      findsOneWidget,
    );
    expect(find.byType(BlockedAccountScreen), findsOneWidget);

    server
      ..offline = false
      ..blocked = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.home);
    expect(container.read(accountRestrictionProvider), isNull);
    expect(router.canPop(), isFalse);
  });

  testWidgets('a refresh response can confirm the block by itself', (
    tester,
  ) async {
    final server = _Server();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();
    final profileRequests = server.adapter.sent.where((r) => r.path == mePath);
    final profileRequestCount = profileRequests.length;

    server.blocked = true;
    final session = container.read(authSessionProvider);
    final current = session.token;
    await tester.pump();
    final refresh = session.refreshToken(tokenUsedForRequest: await current);
    await tester.pumpAndSettle();
    await refresh;

    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    expect(router.canPop(), isFalse);
    expect(find.text(_reason), findsOneWidget);
    expect(container.read(accountRestrictionProvider)?.decisionId, _decision);
    expect(profileRequests, hasLength(profileRequestCount));
  });

  testWidgets('ordinary revocation on resume returns to sign-in', (
    tester,
  ) async {
    final server = _Server();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();

    server.revoked = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(router.state.matchedLocation, AppRoutes.signIn);
    expect(router.canPop(), isFalse);
    expect(container.read(accountRestrictionProvider), isNull);
  });

  testWidgets('revoked device confirms the block after reconnecting', (
    tester,
  ) async {
    final connectivity = StreamController<bool>();
    addTearDown(connectivity.close);
    final server = _Server();
    final realtime = FakeCentrifugeClient();
    addTearDown(realtime.close);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
      network: connectivity.stream,
      overrides: [realtimeClientProvider.overrideWithValue(realtime)],
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();
    final firstRefresh = server.adapter.sent
        .where((r) => r.path == _refresh)
        .length;

    server
      ..revoked = true
      ..blocked = true
      ..confirmRevocation = true
      ..offline = true;
    realtime.failUnauthorized(code: 3503);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Verify account access'), findsOneWidget);
    expect(find.text(_reason), findsNothing);

    connectivity.add(false);
    await tester.pumpAndSettle();
    server.offline = false;
    connectivity.add(true);
    await tester.pumpAndSettle();
    expect(find.text('Account blocked'), findsOneWidget);
    expect(find.text(_reason), findsOneWidget);
    expect(find.textContaining('13:04'), findsOneWidget);
    expect(find.textContaining('UTC+3'), findsOneWidget);
    expect(router.canPop(), isFalse);
    expect(await container.read(authSessionProvider).token, isNull);
    expect(await container.read(authStorageProvider).read(), isNull);
    final attempts = server.adapter.sent
        .where((r) => r.path == _refresh)
        .skip(firstRefresh)
        .toList();
    expect(attempts.length, greaterThan(1));
    final key = attempts.first.headers[idempotencyKeyHeader];
    expect(key, isA<String>());
    for (final attempt in attempts) {
      expect(attempt.headers['Authorization'], isNull);
      expect(attempt.headers[idempotencyKeyHeader], key);
      expect(attempt.json, attempts.first.json);
    }

    for (final path in [
      AppRoutes.appealsDecisionOf(_decision),
      AppRoutes.blockedDataExports,
      AppRoutes.blockedAccountDeletion,
      AppRoutes.settings,
    ]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    }
    expect(find.text('Appeal the block'), findsNothing);
    expect(find.text('Export my data'), findsNothing);
    expect(find.text('Delete account'), findsNothing);

    await tester.tap(find.text('Sign in again'));
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.signIn);
    expect(find.text(_reason), findsNothing);
    await _login(tester, container);

    expect(find.text('Appeal the block'), findsOneWidget);
    expect(find.text('Delete account'), findsOneWidget);
    final export = find.text('Export my data');
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.blockedDataExports);
    expect(find.text('You have no export requests yet.'), findsOneWidget);
    expect(
      server.adapter.sent
          .singleWhere((r) => r.path == _exports)
          .headers['Authorization'],
      'Bearer access-2',
    );

    server.blocked = false;
    router.pop();
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.home);
  });

  testWidgets('revoked sessions sign out before the restricted sign-in', (
    tester,
  ) async {
    final server = _Server();
    final client = FakeCentrifugeClient();
    addTearDown(client.close);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
      overrides: [realtimeClientProvider.overrideWithValue(client)],
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.settings));
    await tester.pumpAndSettle();

    server
      ..revoked = true
      ..blocked = true
      ..offline = true;
    client.failUnauthorized(code: 3503);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Verify account access'), findsOneWidget);
    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    server.offline = false;
    await tester.tap(find.text('Check status'));
    await tester.pumpAndSettle();
    expect(server.adapter.sent.where((r) => r.path == _refresh), hasLength(2));
    expect(router.state.matchedLocation, AppRoutes.signIn);
    expect(router.canPop(), isFalse);
    expect(container.read(accountRestrictionProvider), isNull);
    await _login(tester, container);
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
    expect(container.read(accountRestrictionProvider)?.decisionId, _decision);
  });

  testWidgets(
    'a late denial from the prior account cannot block the new session',
    (tester) async {
      final adapter = _DelayedProfile();
      final server = _Server(transport: adapter);
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server.adapter,
      );
      final router = container.read(appRouterProvider);
      unawaited(router.push(AppRoutes.settings));
      await tester.pumpAndSettle();
      final reply = Completer<ResponseBody>();
      adapter.nextProfile = reply;
      final request = container.read(campusApiProvider).profile.getMe();
      final denied = expectLater(request, throwsA(isA<DioException>()));
      await tester.pumpAndSettle();
      expect(adapter.nextProfile, isNull);

      final signOut = container.read(authServiceProvider).signOut();
      await tester.pumpAndSettle();
      await signOut;
      await _login(tester, container);
      reply.complete(problemBody(403, 'account_blocked'));
      await tester.pumpAndSettle();
      await denied;

      expect(container.read(accountRestrictionProvider), isNull);
      expect(router.state.matchedLocation, AppRoutes.home);
      expect(router.canPop(), isFalse);
    },
  );

  testWidgets(
    'restored restriction survives offline start and rechecks on reconnect',
    (tester) async {
      final connectivity = StreamController<bool>();
      addTearDown(connectivity.close);
      final server = _Server()
        ..blocked = true
        ..offline = true;
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server.adapter,
        network: connectivity.stream,
        secure: {
          ...signedInStorage,
          AuthStorage.refreshTokenKey: jsonEncode({
            'refresh': testRefreshToken,
            'restriction': const AccountRestriction(
              reason: _reason,
              decisionId: _decision,
              cityTimezone: 'Europe/Minsk',
            ),
          }),
        },
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('No scheduled end'), findsOneWidget);
      connectivity.add(false);
      await tester.pumpAndSettle();
      server
        ..blocked = false
        ..offline = false;
      connectivity.add(true);
      await tester.pumpAndSettle();
      expect(find.byType(BlockedAccountScreen), findsNothing);
      expect(
        container.read(appRouterProvider).state.matchedLocation,
        AppRoutes.home,
      );
    },
  );
}
