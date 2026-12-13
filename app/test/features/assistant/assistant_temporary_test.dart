import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_temporary_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_temporary.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a broken temporary response warns before another request', (
    tester,
  ) async {
    final api = _TemporaryFixture();
    await _mount(tester, api);
    final pending = StreamController<AssistantUpdate>();
    api.pending = pending;
    await tester.enterText(find.byType(TextField), 'Question');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    pending.add(const AssistantDelta('Partial'));
    await tester.pump();
    pending.addError(const FormatException());
    await pending.close();
    await tester.pumpAndSettle();
    expect(find.text('Question'), findsOneWidget);
    expect(find.textContaining('quota again'), findsOneWidget);
    expect(api.contexts, hasLength(1));
    api.pending = null;
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(api.contexts.last, isEmpty);
    expect(find.text('Answer to Question'), findsOneWidget);
    expect(find.textContaining('quota again'), findsNothing);
  });

  testWidgets('evicts the oldest visible temporary exchange', (tester) async {
    final api = _TemporaryFixture();
    await _mount(tester, api);
    for (var number = 0; number < 13; number++) {
      await tester.enterText(find.byType(TextField), 'Question $number');
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
    }
    final transcript = tester.widget<ListView>(find.byType(ListView));
    expect(transcript.childrenDelegate.estimatedChildCount, 12);
    expect(find.text('Answer to Question 12'), findsOneWidget);
    expect(api.contexts.last.map((turn) => turn.prompt), [
      'Question 11',
      'Question 10',
      'Question 9',
      'Question 8',
      'Question 7',
      'Question 6',
    ]);
  });

  testWidgets('temporary history is sent only until the app is backgrounded', (
    tester,
  ) async {
    final api = _TemporaryFixture();
    await _mount(tester, api);
    expect(find.textContaining('Text only'), findsOneWidget);
    expect(find.textContaining('provider processes the text'), findsOneWidget);
    Future<void> ask(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
    }

    await ask('First');
    expect(find.text('Answer to First'), findsOneWidget);
    await ask('Second');
    expect(api.contexts[1].single.prompt, 'First');
    await tester.enterText(find.byType(TextField), 'Unsent draft');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Unsent draft'), findsNothing);
    expect(find.text('Answer to First'), findsNothing);
    expect(find.text('Answer to Second'), findsNothing);
    await ask('Third');
    expect(api.contexts[2], isEmpty);
  });

  testWidgets(
    'covering a temporary route cancels a pending answer and forgets it',
    (tester) async {
      final api = _TemporaryFixture();
      final router = await _mount(tester, api);
      final pending = StreamController<AssistantUpdate>();
      api.pending = pending;
      await tester.enterText(find.byType(TextField), 'Do not keep this');
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      pending.add(const AssistantDelta('Temporary partial reply'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Temporary partial reply'), findsOneWidget);

      unawaited(router.push<void>('/other'));
      await tester.pumpAndSettle();
      expect(api.lastCancel?.isCancelled, isTrue);
      pending.add(const AssistantDelta('Late secret update'));
      await pending.close();
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Do not keep this'), findsNothing);
      expect(find.text('Temporary partial reply'), findsNothing);
      expect(find.text('Late secret update'), findsNothing);
    },
  );
}

Future<GoRouter> _mount(WidgetTester tester, _TemporaryFixture api) async {
  final observer = RouteObserver<ModalRoute<dynamic>>();
  final router = GoRouter(
    observers: [observer],
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => TemporaryAssistantScreen(observer: observer),
      ),
      GoRoute(
        path: '/other',
        builder: (_, _) => const Scaffold(body: Text('Other screen')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        temporaryAssistantApiProvider.overrideWithValue(api),
        networkStatusProvider.overrideWithValue(true),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

class _TemporaryFixture implements TemporaryAssistantApi {
  final contexts = <List<AssistantTemporaryContext>>[];
  StreamController<AssistantUpdate>? pending;
  CancelToken? lastCancel;

  @override
  Future<AssistantTemporaryOptions> options(CancelToken cancel) async =>
      const AssistantTemporaryOptions(
        providerConsentRequired: false,
        messageMaxChars: 2000,
      );

  @override
  Stream<AssistantUpdate> send(
    String text,
    String key,
    List<AssistantTemporaryContext> history,
    CancelToken cancel,
  ) {
    contexts.add(history);
    lastCancel = cancel;
    if (pending case final stream?) return stream.stream;
    return Stream.value(
      AssistantDone(
        AssistantExchange.fromJson({
          'id': 'ephemeral',
          'created_at': '2026-12-12T10:00:00Z',
          'prompt': text,
          'answer': 'Answer to $text',
          'tokens': 5,
          'listing_ids': <String>[],
          'read_calls': <String>[],
        }),
      ),
    );
  }
}
