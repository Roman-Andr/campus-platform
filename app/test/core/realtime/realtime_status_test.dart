import 'dart:async';

import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/realtime/realtime_channel.dart';
import 'package:campus/src/core/realtime/realtime_config.dart';
import 'package:campus/src/core/realtime/realtime_failure.dart';
import 'package:campus/src/core/realtime/realtime_models.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/realtime/realtime_status_view.dart';
import 'package:campus/src/core/realtime/realtime_tokens.dart';
import 'package:campus/src/core/time/city_time.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import 'fake_centrifuge.dart';
import 'realtime_test_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '01890a5d-ac96-774b-bcce-b302099a8058';
  final channel = RealtimeChannel.personal(userId);
  final ru = lookupAppLocalizations(const Locale('ru'));

  setUpAll(() async {
    await initializeDateFormatting('ru');
    await initializeDateFormatting('en');
  });

  late RealtimeTestServer server;
  late FakeCentrifugeClient client;
  late ProviderContainer container;
  late RealtimeService service;

  Future<void> createService() async {
    server = RealtimeTestServer();
    client = FakeCentrifugeClient();
    container = ProviderContainer(
      overrides: apiOverrides(
        adapter: server.adapter,
        secure: signedInStorage,
        overrides: [realtimeClientProvider.overrideWithValue(client)],
      ),
    );
    addTearDown(container.dispose);
    await container.read(authStatusProvider.future);
    client.connectionToken = () =>
        container.read(realtimeTokensProvider).connectionToken();
    service = container.read(realtimeServiceProvider.notifier);
  }

  /// Lets token refresh, API calls and stream events finish.
  Future<void> settle() async {
    await pumpEventQueue(times: 100);
    await Future<void>.delayed(Duration.zero);
    await pumpEventQueue(times: 100);
  }

  Widget app(Widget home) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('ru'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: Scaffold(body: home),
    ),
  );

  testWidgets('a healthy connection shows no status bar', (tester) async {
    await tester.runAsync(() async {
      await createService();
      service.subscribe(channel, reload: () async {});
      await settle();
    });
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );
    await tester.pump();

    expect(find.text('content'), findsOneWidget);
    expect(find.text(ru.realtimeReconnecting), findsNothing);
  });

  testWidgets('only a reconnect lasting through the grace period is shown', (
    tester,
  ) async {
    const delay = Duration(seconds: 2);
    const tick = Duration(milliseconds: 1);
    final status = _BannerTestService();
    container = ProviderContainer(
      overrides: [
        realtimeServiceProvider.overrideWith(() => status),
        realtimeConfigProvider.overrideWithValue(
          RealtimeConfig(
            url: Uri.parse('ws://localhost/connection/websocket'),
            minReconnectDelay: Duration.zero,
            maxReconnectDelay: Duration.zero,
            minResubscribeDelay: Duration.zero,
            maxResubscribeDelay: Duration.zero,
            tokenRefreshMargin: Duration.zero,
            reconnectBannerDelay: delay,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );

    status.reconnect();
    await tester.pump(delay - tick);
    expect(find.text(ru.realtimeReconnecting), findsNothing);

    status.restore();
    await tester.pump(delay);
    expect(find.text(ru.realtimeReconnecting), findsNothing);

    status.reconnect();
    await tester.pump(delay - tick);
    expect(find.text(ru.realtimeReconnecting), findsNothing);
    status.reconnect();
    await tester.pump(tick);
    expect(find.text(ru.realtimeReconnecting), findsOneWidget);

    status.restore(stale: true);
    await tester.pump();
    expect(find.text(ru.realtimeUpdating), findsOneWidget);

    status.restore();
    await tester.pump();
    expect(find.text(ru.realtimeUpdating), findsNothing);

    status.reconnect();
    await tester.pump();
    status.reject();
    await tester.pump();
    expect(find.text(ru.realtimeChannelForbidden), findsOneWidget);

    status.restore();
    await tester.pump();
    status.reconnect();
    await tester.pump();
    status.reject(kind: RealtimeFailureKind.historyLost);
    await tester.pump();
    expect(find.text(ru.realtimeHistoryLost), findsOneWidget);
  });

  testWidgets('the banner remains accessible above routed content', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final status = _BannerTestService();
    container = ProviderContainer(
      overrides: [realtimeServiceProvider.overrideWith(() => status)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, child) => RealtimeStatusBanner(child: child!),
          home: const Scaffold(body: Text('content')),
        ),
      ),
    );

    status.reconnect();
    await tester.pump(
      container.read(realtimeConfigProvider).reconnectBannerDelay,
    );
    expect(find.text(ru.realtimeReconnecting), findsOneWidget);
    expect(find.bySemanticsLabel(ru.realtimeReconnecting), findsOneWidget);
    expect(find.bySemanticsLabel('content'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('showing or hiding a banner preserves the content subtree', (
    tester,
  ) async {
    final status = _BannerTestService();
    container = ProviderContainer(
      overrides: [realtimeServiceProvider.overrideWith(() => status)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      app(
        const RealtimeStatusBanner(
          child: Column(children: [Text('content'), TextField()]),
        ),
      ),
    );
    final content = tester.element(find.text('content'));
    await tester.enterText(find.byType(TextField), 'unsent message');

    status.reconnect();
    await tester.pump(
      container.read(realtimeConfigProvider).reconnectBannerDelay,
    );
    expect(find.text(ru.realtimeReconnecting), findsOneWidget);
    expect(tester.element(find.text('content')), same(content));
    expect(find.text('unsent message'), findsOneWidget);

    container.read(networkStatusProvider.notifier).unreachable();
    await tester.pump();
    expect(find.text(ru.realtimeReconnecting), findsNothing);
    expect(tester.element(find.text('content')), same(content));

    container.read(networkStatusProvider.notifier).reachable();
    await tester.pump();
    expect(find.text(ru.realtimeReconnecting), findsOneWidget);
    expect(tester.element(find.text('content')), same(content));

    status.restore();
    await tester.pump();
    expect(find.text(ru.realtimeReconnecting), findsNothing);
    expect(tester.element(find.text('content')), same(content));
    expect(find.text('unsent message'), findsOneWidget);
  });

  testWidgets('a zero grace period shows a reconnect immediately', (
    tester,
  ) async {
    final status = _BannerTestService();
    final config = RealtimeConfig.fromEnvironment();
    container = ProviderContainer(
      overrides: [
        realtimeServiceProvider.overrideWith(() => status),
        realtimeConfigProvider.overrideWithValue(
          RealtimeConfig(
            url: config.url,
            minReconnectDelay: config.minReconnectDelay,
            maxReconnectDelay: config.maxReconnectDelay,
            minResubscribeDelay: config.minResubscribeDelay,
            maxResubscribeDelay: config.maxResubscribeDelay,
            tokenRefreshMargin: config.tokenRefreshMargin,
            reconnectBannerDelay: Duration.zero,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );

    status.reconnect();
    await tester.pump();
    expect(find.text(ru.realtimeReconnecting), findsOneWidget);

    status.restore();
    await tester.pump();
    expect(find.text(ru.realtimeReconnecting), findsNothing);
  });

  testWidgets('disposing a banner cancels the reconnect timer', (tester) async {
    final status = _BannerTestService();
    container = ProviderContainer(
      overrides: [realtimeServiceProvider.overrideWith(() => status)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );

    status.reconnect();
    await tester.pump();
    await tester.pumpWidget(app(const Text('replacement')));
    await tester.pump(
      container.read(realtimeConfigProvider).reconnectBannerDelay,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('replacement'), findsOneWidget);
  });

  testWidgets('a forbidden channel shows a localized status bar', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await createService();
      server.forbiddenChannels.add(channel.name);
      service.subscribe(channel, reload: () async {});
      await settle();
    });
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );
    await tester.pump();

    expect(find.text(ru.realtimeChannelForbidden), findsOneWidget);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('a network error is shown and disappears after a retry', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await createService();
      server.connectionTokenNetworkFailures = 10;
      service.subscribe(channel, reload: () async {});
      await settle();
      // The failed request marked the device offline, so the strip stays
      // hidden and the offline banner speaks for the network.
      expect(service.state.failure?.kind, RealtimeFailureKind.network);
      container.read(networkStatusProvider.notifier).reachable();
    });
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );
    await tester.pump();
    expect(find.text(ru.realtimeNetworkLost), findsOneWidget);

    await tester.runAsync(() async {
      server.connectionTokenNetworkFailures = 0;
      await client.retryConnect();
      await settle();
    });
    await tester.pump();

    expect(find.text(ru.realtimeNetworkLost), findsNothing);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('a background reload shares the reconnect grace period', (
    tester,
  ) async {
    final gate = Completer<void>();
    await tester.runAsync(() async {
      await createService();
      var reloads = 0;
      service.subscribe(
        channel,
        reload: () async {
          reloads++;
          if (reloads == 2) await gate.future;
        },
      );
      await settle();
    });
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );
    await tester.pump();

    await tester.runAsync(() async {
      await service.handleLifecycleState(AppLifecycleState.paused);
      await settle();
    });
    final resume = service.handleLifecycleState(AppLifecycleState.resumed);
    final delay = container.read(realtimeConfigProvider).reconnectBannerDelay;
    const tick = Duration(milliseconds: 1);
    await tester.pump(delay - tick);
    expect(service.state.stale, isTrue);
    expect(find.text(ru.realtimeUpdating), findsNothing);
    await tester.pump(tick);
    expect(find.text(ru.realtimeUpdating), findsOneWidget);

    await tester.runAsync(() async {
      gate.complete();
      await resume;
      await settle();
    });
    await tester.pump();

    expect(find.text(ru.realtimeUpdating), findsNothing);
    expect(service.state.isDegraded, isFalse);
  });

  testWidgets('a quick background reload never shows a reconnect banner', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await createService();
      service.subscribe(channel, reload: () async {});
      await settle();
    });
    await tester.pumpWidget(
      app(const RealtimeStatusBanner(child: Text('content'))),
    );

    await tester.runAsync(() async {
      await service.handleLifecycleState(AppLifecycleState.hidden);
      await settle();
    });
    final resume = service.handleLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text(ru.realtimeUpdating), findsNothing);
    expect(find.text(ru.realtimeReconnecting), findsNothing);

    await tester.runAsync(() async {
      await resume;
      await settle();
    });
    await tester.pump(
      container.read(realtimeConfigProvider).reconnectBannerDelay,
    );
    expect(service.state.isDegraded, isFalse);
    expect(find.text(ru.realtimeUpdating), findsNothing);
    expect(find.text(ru.realtimeReconnecting), findsNothing);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('the status view shows the last event in the city zone', (
    tester,
  ) async {
    final status = RealtimeChannelStatus(
      channel: channel,
      phase: RealtimeSubscriptionPhase.subscribed,
      lastEventAt: DateTime.utc(2026, 11, 16, 13),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: RealtimeStatusView(
            status: status,
            timezone: 'Asia/Yekaterinburg',
            city: 'Пермь',
            deviceLocation: cityLocation('Europe/Moscow'),
          ),
        ),
      ),
    );

    expect(find.text(ru.realtimeConnected), findsOneWidget);
    expect(
      find.text(ru.realtimeLastEvent('18:00, Пермь, UTC+5')),
      findsOneWidget,
    );
  });
}

class _BannerTestService extends RealtimeService {
  @override
  RealtimeStatus build() => const RealtimeStatus(
    phase: RealtimeConnectionPhase.connected,
    activeSubscriptions: 1,
  );

  void reconnect() {
    state = const RealtimeStatus(
      phase: RealtimeConnectionPhase.reconnecting,
      activeSubscriptions: 1,
    );
  }

  void restore({bool stale = false}) {
    state = RealtimeStatus(
      phase: RealtimeConnectionPhase.connected,
      activeSubscriptions: 1,
      stale: stale,
    );
  }

  void reject({RealtimeFailureKind kind = RealtimeFailureKind.forbidden}) {
    state = RealtimeStatus(
      phase: RealtimeConnectionPhase.reconnecting,
      activeSubscriptions: 1,
      failure: RealtimeFailure(kind),
    );
  }
}
