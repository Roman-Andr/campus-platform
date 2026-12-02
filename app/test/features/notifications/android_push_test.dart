import 'dart:async';

import 'package:campus/src/core/auth/auth_service.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/notifications/application/android_push_runtime.dart';
import 'package:campus/src/features/notifications/data/android_push.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';

const _channel = MethodChannel('campus/android_push');
const _pushPath = '/api/v1/notifications/push-token';
const _inboxPath = '/api/v1/notifications';
const _target = {'notification_id': 'n3', 'sequence': '3'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a platform reference must have a positive inbox sequence', () {
    final target = AndroidPushReference.fromPlatform(_target);
    expect(target?.id, 'n3');
    expect(target?.sequence, 3);
    expect(
      AndroidPushReference.fromPlatform({
        'notification_id': 'n3',
        'sequence': '0',
      }),
      isNull,
    );
  });

  late FakeHttpAdapter server;
  late List<String> operations;
  late List<Map<Object?, Object?>> activations;
  late bool permission;
  late String token;
  late Map<String, String>? pendingOpen;
  late int disconnected;
  late int lookupStatus;
  late Map<String, Object?> inboxItem;
  late StreamController<bool> network;

  setUp(() {
    operations = [];
    activations = [];
    permission = true;
    token = 'initial-installation-token';
    pendingOpen = null;
    disconnected = 0;
    lookupStatus = 200;
    inboxItem = notificationJson(id: 'n3', sequence: 3);
    network = StreamController<bool>();
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'available':
          return true;
        case 'permission':
          return permission;
        case 'token':
          return token;
        case 'activate':
          activations.add(
            Map<Object?, Object?>.of(call.arguments as Map<Object?, Object?>),
          );
          return true;
        case 'clear':
          operations.add('clear');
          pendingOpen = null;
          return true;
        case 'takeOpen':
          final result = pendingOpen;
          pendingOpen = null;
          return result;
        default:
          throw StateError('Unknown Android method: ${call.method}');
      }
    });

    server = FakeHttpAdapter(notifications: null);
    server.route((options) {
      switch (options.path) {
        case '/api/v1/auth/token/refresh':
          return jsonBody(200, tokensJson(1));
        case '/api/v1/auth/sign-out':
          operations.add('sign-out');
          return jsonBody(204);
        case _pushPath:
          operations.add(options.method);
          if (options.method == 'PUT' && disconnected > 0) {
            disconnected--;
            throw DioException.connectionError(
              requestOptions: options,
              reason: 'Test connection reset',
            );
          }
          return jsonBody(204);
        case _inboxPath:
          if (lookupStatus == 403) return problemBody(403, 'forbidden');
          return jsonBody(200, notificationPage([inboxItem]));
        case '$_inboxPath/read':
          return jsonBody(200, {'sequence': 3, 'unread_count': 0});
        default:
          throw StateError('Unexpected ${options.method} ${options.path}');
      }
    });
  });

  tearDown(() {
    unawaited(network.close());
    _messenger.setMockMethodCallHandler(_channel, null);
  });

  Future<ProviderContainer> start(WidgetTester tester) async {
    late final AndroidPushRuntime runtime;
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('Home')),
        GoRoute(
          path: AppRoutes.notifications,
          builder: (_, _) => const Text('Notifications'),
        ),
        GoRoute(
          path: '/listings/:id',
          builder: (_, state) => Text('Listing ${state.pathParameters['id']}'),
        ),
        for (final path in [
          AppRoutes.chatPath,
          AppRoutes.placeOfferPath,
          '/listings/:id/interactions/:interactionId',
        ])
          GoRoute(
            path: path,
            builder: (_, state) => Text(state.uri.toString()),
          ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        ...apiOverrides(
          adapter: server,
          secure: signedInStorage,
          network: network.stream,
        ),
        appRouterProvider.overrideWithValue(router),
        beforeSignOutProvider.overrideWithValue(() => runtime.signingOut()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(router.dispose);
    await container.read(authStatusProvider.future);
    await container.read(settingsControllerProvider.future);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    runtime = AndroidPushRuntime(container)..start();
    addTearDown(runtime.dispose);
    await tester.pumpAndSettle();
    return container;
  }

  List<SentRequest> pushRequests(String method) => server.sent
      .where((request) => request.path == _pushPath && request.method == method)
      .toList();

  testWidgets('registers, rotates the token and refreshes localized copy', (
    tester,
  ) async {
    final container = await start(tester);

    expect(pushRequests('PUT').single.json, {'token': token});
    expect(activations.last['account'], userJson['id']);
    expect(activations.last['allowText'], isFalse);
    expect(
      activations.last['copy'],
      containsPair('body_en', 'You have a new notification.'),
    );

    token = 'rotated-installation-token';
    await _changed();
    await tester.pumpAndSettle();
    expect(pushRequests('PUT').last.json, {'token': token});
    expect(
      pushRequests('PUT').map((request) => request.headers['Idempotency-Key']),
      hasLength(2),
    );
    expect(
      pushRequests('PUT').first.headers['Idempotency-Key'],
      isNot(pushRequests('PUT').last.headers['Idempotency-Key']),
    );

    await container
        .read(settingsControllerProvider.notifier)
        .setLanguage(AppLanguage.russian);
    await tester.pumpAndSettle();
    expect(pushRequests('PUT'), hasLength(2));
    expect(activations.last['copy'], containsPair('language', 'ru'));
  });

  testWidgets('denying OS permission keeps the inbox accessible', (
    tester,
  ) async {
    permission = false;
    final container = await start(tester);

    expect(pushRequests('PUT'), isEmpty);
    expect(activations, isEmpty);
    container.read(appRouterProvider).go(AppRoutes.notifications);
    await tester.pumpAndSettle();
    expect(find.text('Notifications'), findsOneWidget);
  });

  testWidgets('a failed registration keeps its key when the network returns', (
    tester,
  ) async {
    disconnected = testApiConfig.retryDelays.length + 1;
    await start(tester);

    expect(activations, isEmpty);
    final failed = pushRequests('PUT');
    expect(failed, hasLength(testApiConfig.retryDelays.length + 1));

    network.add(true);
    await tester.pumpAndSettle();

    final key = failed.first.headers['Idempotency-Key'];
    expect(key, isNotNull);
    expect(pushRequests('PUT'), hasLength(failed.length + 1));
    expect(
      pushRequests('PUT').map((request) => request.headers['Idempotency-Key']),
      everyElement(key),
    );
    expect(activations.last['token'], token);
  });

  testWidgets(
    'a cold tap resolves the reference through the authorized inbox',
    (tester) async {
      pendingOpen = _target;
      await start(tester);

      expect(find.text('Listing listing-1'), findsOneWidget);
      final lookup = server.sent.firstWhere(
        (request) =>
            request.path == _inboxPath && request.query['after_sequence'] == 2,
      );
      expect(lookup.headers['Authorization'], 'Bearer access-1');
      expect(lookup.query, {'after_sequence': 2, 'ascending': true, 'size': 1});
    },
  );

  for (final (type, params, location) in [
    (
      'message.received',
      {'chat_id': 'chat-1', 'message_sequence': 12},
      '/chats/chat-1?message=12',
    ),
    (
      'listing.cancelled',
      {'listing_id': 'listing-1', 'interaction_id': 'interaction-1'},
      '/listings/listing-1/interactions/interaction-1',
    ),
    (
      'listing.purchase.payment',
      {'listing_id': 'listing-1', 'interaction_id': 'share-1'},
      '/listings/listing-1/interactions/share-1',
    ),
    (
      'listing.offer',
      {'listing_id': 'listing-1', 'entry_id': 'entry-1'},
      '/offers/listing-1?entry=entry-1',
    ),
  ]) {
    testWidgets('a local Android tap opens $type in context', (tester) async {
      inboxItem = {
        ...notificationJson(id: 'n3', sequence: 3, type: type),
        'params': params,
      };
      pendingOpen = _target;
      await start(tester);
      expect(find.text(location), findsOneWidget);
    });
  }

  testWidgets('a forbidden lookup opens the inbox without the push target', (
    tester,
  ) async {
    final container = await start(tester);
    expect(find.text('Home'), findsOneWidget);

    lookupStatus = 403;
    pendingOpen = _target;
    await _changed();
    await tester.pumpAndSettle();
    expect(find.text('Listing listing-1'), findsNothing);
    expect(find.text('Notifications'), findsOneWidget);
    expect(
      container.read(appRouterProvider).state.uri.path,
      AppRoutes.notifications,
    );
  });

  testWidgets('sign-out clears the local gate before removing the token', (
    tester,
  ) async {
    final container = await start(tester);
    pendingOpen = _target;

    final signingOut = container.read(authServiceProvider).signOut();
    await tester.pumpAndSettle();
    await signingOut;
    expect(operations.take(4), ['PUT', 'clear', 'DELETE', 'sign-out']);
    expect(pendingOpen, isNull);
    expect(find.text('Home'), findsOneWidget);

    const nextAccount = '7041887c-488a-4497-8f1d-684b26eb4ee6';
    server.me = {...server.me!, 'id': nextAccount};
    final newSession = container
        .read(authSessionProvider)
        .setToken(
          AuthToken(
            accessToken: 'access-2',
            refreshToken: 'refresh-2',
            expiresAt: DateTime.now().add(const Duration(minutes: 10)),
          ),
        );
    await tester.pumpAndSettle();
    await newSession;
    expect(activations.last['account'], nextAccount);
    expect(find.text('Listing listing-1'), findsNothing);
  });
}

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

Future<void> _changed() async {
  await _messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('changed')),
    (_) {},
  );
}
