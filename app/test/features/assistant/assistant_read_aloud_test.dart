import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:campus/src/features/assistant/presentation/assistant_speech_text.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('campus/assistant_speech');
Map<Object?, Object?> _arguments(MethodCall call) =>
    call.arguments as Map<Object?, Object?>;

final _messenger =
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

const _visibleAnswer = r'''# Campus notices

See [the library](https://private.example.test?token=hidden).
The answer is $x^2$. Complex $sum_{n=1}^5 n$.

```
print("don't read this source")
```

<span>Useful text.</span>
''';

class _History implements AssistantApi {
  bool removedOnReload = false;
  bool clearedOnSend = false;

  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) async => AssistantHistory.fromJson({
    'items': removedOnReload
        ? <Object?>[]
        : [
            {
              'id': 'latest',
              'created_at': '2026-12-03T10:00:00Z',
              'prompt': 'DO NOT READ THE PRIVATE QUESTION',
              'answer': _visibleAnswer,
              'read_calls': ['DO NOT READ A TOOL NAME'],
              'tokens': 32,
              'listing_ids': <String>[],
            },
            {
              'id': 'older',
              'created_at': '2026-12-03T09:00:00Z',
              'prompt': 'Older question',
              'answer': 'Older reply only.',
              'read_calls': <String>[],
              'tokens': 25,
              'listing_ids': <String>[],
            },
          ],
    'next_page': null,
    'provider_consent_required': false,
    'message_max_chars': 2000,
  });

  @override
  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => throw UnimplementedError();

  @override
  Future<AssistantActionCard> selectMeetingOption(
    String turnId,
    String choiceId,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) async => throw UnimplementedError();

  @override
  Future<AssistantActionCard> resolve(
    AssistantActionCard card,
    AssistantDecision decision,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => throw UnimplementedError();

  @override
  Stream<AssistantUpdate> send(
    String text,
    String key,
    CancelToken cancel, {
    List<String> photoIds = const [],
    List<String> reusedPhotoIds = const [],
    String? conversationId,
    AssistantContextRef? context,
    String? documentExcerpt,
    QuoteLocator? quote,
  }) {
    if (!clearedOnSend) throw UnimplementedError();
    return Stream.error(
      ProblemFailure(
        Problem.fromJson({
          'type': 'urn:problem:campus:assistant-cleared',
          'title': 'Assistant history cleared',
          'status': 409,
          'code': 'assistant-cleared',
        }),
      ),
    );
  }
}

Future<void> _mount(
  WidgetTester tester, {
  _History? history,
  bool online = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        networkStatusProvider.overrideWithValue(online),
        assistantApiProvider.overrideWithValue(history ?? _History()),
      ],
      child: MaterialApp(
        theme: CampusTheme.build(PaletteId.sky, Brightness.light),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: const AssistantScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _PlaybackFixture {
  final calls = <MethodCall>[];
  final active = <String, Completer<String>>{};

  void install() {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      final id = _arguments(call)['id'] as String;
      switch (call.method) {
        case 'play':
          return (active[id] = Completer<String>()).future;
        case 'pause':
        case 'resume':
          return true;
        case 'stop':
          active.remove(id)?.complete('stopped');
          return null;
        default:
          throw StateError('Unexpected method: ${call.method}');
      }
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => _messenger.setMockMethodCallHandler(_channel, null));

  for (final locale in ['en', 'ru']) {
    test('speech keeps metadata and omits data URIs ($locale)', () {
      final label = locale == 'ru' ? 'Данные' : 'Data';
      final spoken = assistantSpeechChunks(
        '$label metadata:42 data:text/plain,private',
        lookupAppLocalizations(Locale(locale)),
      );
      expect(spoken, ['$label metadata:42']);
    });
  }

  test('local speech projection drops URLs, HTML and raw TeX or code', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final spoken = assistantSpeechChunks(_visibleAnswer, en)!.join(' ');
    expect(spoken, contains('Campus notices'));
    expect(spoken, contains('See the library'));
    expect(spoken, contains('x to the power of 2'));
    expect(spoken, contains('Formula shown on screen.'));
    expect(spoken, contains('Code shown on screen.'));
    expect(spoken, contains('Useful text.'));
    expect(spoken, isNot(contains('token=')));
    expect(spoken, isNot(contains('<span>')));
    expect(spoken, isNot(contains(r'\sum')));
    expect(spoken, isNot(contains('read this source')));

    final ru = lookupAppLocalizations(const Locale('ru'));
    final russian = assistantSpeechChunks(
      r'Пример $\frac{3}{4}$ и $x+1$.',
      ru,
    )!.join(' ');
    expect(russian, contains('3 делить на 4'));
    expect(russian, contains('x плюс 1'));
    expect(assistantSpeechChunks('x' * 24001, en), isNull);
    final chunks = assistantSpeechChunks('я' * 650, ru)!;
    expect(chunks, hasLength(3));
    expect(chunks.every((chunk) => chunk.length <= 260), isTrue);
    expect(chunks.join(), 'я' * 650);
  });

  test('HTML comments and disguised or signed addresses are not spoken', () {
    final en = lookupAppLocalizations(const Locale('en'));
    const answer =
        'Visible text. <!-- hidden_comment_1 --> Still visible.\n\n'
        'Protocol relative //private.example.test/token_string.\n'
        'Encoded %2F%2Fsecret.example.test/abc.\n'
        'Signed /api/v1/file?a=1&signature=not-spoken.\n'
        'Masked h\u200bttps://masked.example.test/a?token=abc.';
    final spoken = assistantSpeechChunks(answer, en)!.join(' ');
    expect(spoken, contains('Visible text'));
    expect(spoken, contains('Still visible'));
    expect(spoken, isNot(contains('hidden_comment_1')));
    expect(spoken, isNot(contains('example.test')));
    expect(spoken, isNot(contains('signature=')));
    expect(spoken, isNot(contains('token=')));
    expect(spoken, isNot(contains('not-spoken')));
  });

  testWidgets(
    'plays only the selected answer, pauses, resumes and stops by request id',
    (tester) async {
      final fixture = _PlaybackFixture()..install();
      await _mount(tester);
      expect(fixture.calls, isEmpty);
      final play = find.byTooltip('Read answer aloud').first;
      await tester.ensureVisible(play);
      await tester.tap(play);
      await tester.pumpAndSettle();
      final request = fixture.calls.single;
      final id = _arguments(request)['id'] as String;
      expect(request.method, 'play');
      expect(_arguments(request)['language'], 'en');
      final spoken = (_arguments(request)['chunks']! as List<Object?>).join(
        ' ',
      );
      expect(spoken, contains('Campus notices'));
      expect(spoken, isNot(contains('DO NOT READ')));
      expect(spoken, isNot(contains('Older reply')));

      await tester.tap(find.byTooltip('Pause reading'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Resume reading'), findsOneWidget);
      await tester.tap(find.byTooltip('Resume reading'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Stop reading'));
      await tester.pumpAndSettle();
      expect(fixture.calls.map((call) => call.method), [
        'play',
        'pause',
        'resume',
        'stop',
      ]);
      expect(
        fixture.calls.map((call) => _arguments(call)['id']),
        everyElement(id),
      );
      expect(find.byTooltip('Pause reading'), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'switching replies and leaving the route stop the correct playback',
    (tester) async {
      final fixture = _PlaybackFixture()..install();
      await _mount(tester);
      final play = find.byTooltip('Read answer aloud');
      await tester.ensureVisible(play.first);
      await tester.tap(play.first);
      await tester.pumpAndSettle();
      final firstId = _arguments(fixture.calls.single)['id'] as String;

      // Center the other reply's button so the app bar cannot cover the tap.
      await Scrollable.ensureVisible(tester.element(play), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(play.hitTestable(), findsOneWidget);
      await tester.tap(play.hitTestable());
      await tester.pumpAndSettle();
      final second = _arguments(fixture.calls.last);
      final secondId = second['id'] as String;
      expect(secondId, isNot(firstId));
      expect(
        (second['chunks']! as List<Object?>).join(' '),
        'Older reply only.',
      );
      expect(fixture.calls.map((call) => call.method), [
        'play',
        'stop',
        'play',
      ]);
      expect(_arguments(fixture.calls[1])['id'], firstId);

      final navigator = Navigator.of(
        tester.element(find.byType(AssistantScreen)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Away'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(fixture.calls.last.method, 'stop');
      expect(_arguments(fixture.calls.last)['id'], secondId);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pause reading'), findsNothing);
      expect(
        fixture.calls.where((call) => call.method == 'play'),
        hasLength(2),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  for (final remoteClear in [false, true]) {
    testWidgets(
      remoteClear
          ? 'remote history clear stops playback and hides its old controls'
          : 'refresh stops speech when the playing answer is no longer loaded',
      (tester) async {
        final fixture = _PlaybackFixture()..install();
        final history = _History();
        await _mount(tester, history: history, online: true);
        final play = find.byTooltip('Read answer aloud').first;
        await tester.ensureVisible(play);
        await tester.tap(play);
        await tester.pumpAndSettle();
        final requestId = _arguments(fixture.calls.single)['id'];
        expect(find.byTooltip('Stop reading'), findsOneWidget);

        if (remoteClear) {
          history.clearedOnSend = true;
          await tester.enterText(find.byType(TextField), 'Still here?');
          await tester.pump();
          await tester.tap(find.widgetWithIcon(IconButton, Icons.send));
        } else {
          history.removedOnReload = true;
          final refresh = tester
              .widget<RefreshIndicator>(find.byType(RefreshIndicator))
              .onRefresh();
          await tester.pump();
          await refresh;
        }
        await tester.pumpAndSettle();

        expect(fixture.calls.map((call) => call.method), ['play', 'stop']);
        expect(_arguments(fixture.calls.last)['id'], requestId);
        expect(find.byTooltip('Stop reading'), findsNothing);
        expect(find.byTooltip('Read answer aloud'), findsNothing);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }

  testWidgets('a missing eligible Android voice keeps the answer visible', (
    tester,
  ) async {
    _messenger.setMockMethodCallHandler(
      _channel,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    await _mount(tester);
    final play = find.byTooltip('Read answer aloud').first;
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(find.textContaining('An installed voice'), findsOneWidget);
    expect(find.text('Campus notices'), findsOneWidget);
    expect(find.byTooltip('Pause reading'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'unsupported platforms show the answer without a dead playback control',
    (tester) async {
      final fixture = _PlaybackFixture()..install();
      await _mount(tester);
      expect(find.byTooltip('Read answer aloud'), findsNothing);
      expect(find.text('Campus notices'), findsOneWidget);
      expect(fixture.calls, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );
}
