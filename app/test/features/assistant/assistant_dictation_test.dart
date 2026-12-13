import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('campus/dictation');
final _messenger =
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

class _AssistantApi implements AssistantApi {
  _AssistantApi({this.maxChars = 2000});

  final int maxChars;
  final prompts = <String>[];

  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) async => AssistantHistory.fromJson({
    'items': <Object?>[],
    'next_page': null,
    'provider_consent_required': false,
    'message_max_chars': maxChars,
  });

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
    prompts.add(text);
    return const Stream.empty();
  }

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
}

Future<void> _mount(
  WidgetTester tester,
  _AssistantApi api, {
  Locale locale = const Locale('en'),
  bool online = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        assistantApiProvider.overrideWithValue(api),
        networkStatusProvider.overrideWithValue(online),
      ],
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        home: const AssistantScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _draft(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

void main() {
  tearDown(() => _messenger.setMockMethodCallHandler(_channel, null));

  testWidgets(
    'explicit RU dictation starts, stops and appends without sending',
    (tester) async {
      final calls = <MethodCall>[];
      final words = Completer<String>();
      _messenger.setMockMethodCallHandler(_channel, (call) {
        calls.add(call);
        return switch (call.method) {
          'available' => Future.value(true),
          'start' => words.future,
          'stop' => Future<Object?>.value(),
          _ => throw StateError('Unexpected call: ${call.method}'),
        };
      });
      final api = _AssistantApi();
      await _mount(tester, api, locale: const Locale('ru'));
      expect(calls.map((call) => call.method), ['available']);
      await tester.enterText(find.byType(TextField), 'Покажи');
      await tester.tap(find.byTooltip('Диктовать на устройстве'));
      await tester.pump();
      expect(calls.last.method, 'start');
      expect(calls.last.arguments, 'ru');
      expect(_draft(tester), 'Покажи');

      await tester.tap(find.byTooltip('Остановить диктовку'));
      await tester.pump();
      expect(calls.last.method, 'stop');
      expect(find.byTooltip('Обработка диктовки'), findsOneWidget);
      words.complete('мои брони');
      await tester.pumpAndSettle();
      expect(_draft(tester), 'Покажи мои брони');
      expect(api.prompts, isEmpty);
      await tester.enterText(find.byType(TextField), 'Покажи мои брони завтра');
      expect(_draft(tester), 'Покажи мои брони завтра');
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'permission denial leaves the English draft and keyboard intact',
    (tester) async {
      _messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'available') return true;
        expect(call.method, 'start');
        expect(call.arguments, 'en');
        throw PlatformException(code: 'permission');
      });
      final api = _AssistantApi();
      await _mount(tester, api);
      final input = find.byType(TextField);
      await tester.enterText(input, 'Typed draft');
      await tester.tap(find.byTooltip('Dictate on device'));
      await tester.pumpAndSettle();
      expect(_draft(tester), 'Typed draft');
      expect(tester.widget<TextField>(input).enabled, isTrue);
      expect(find.textContaining('Allow microphone access'), findsOneWidget);
      expect(api.prompts, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('unsupported recognition leaves ordinary typing enabled', (
    tester,
  ) async {
    final calls = <String>[];
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return false;
    });
    final api = _AssistantApi();
    await _mount(tester, api);
    expect(calls, ['available']);
    expect(find.byTooltip('Dictate on device'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Still editable');
    expect(_draft(tester), 'Still editable');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('over-limit dictation does not replace or truncate the draft', (
    tester,
  ) async {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'available' => true,
        'start' => 'too many extra words',
        _ => throw StateError('Unexpected call: ${call.method}'),
      };
    });
    final api = _AssistantApi(maxChars: 10);
    await _mount(tester, api);
    await tester.enterText(find.byType(TextField), 'Keep me');
    await tester.tap(find.byTooltip('Dictate on device'));
    await tester.pumpAndSettle();
    expect(_draft(tester), 'Keep me');
    expect(find.textContaining('exceed the message length'), findsOneWidget);
    expect(api.prompts, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
    'disposing the chat cancels capture and discards a stale result',
    (tester) async {
      final calls = <String>[];
      final words = Completer<String>();
      _messenger.setMockMethodCallHandler(_channel, (call) {
        calls.add(call.method);
        return switch (call.method) {
          'available' => Future.value(true),
          'start' => words.future,
          'cancel' => Future<Object?>.value(),
          _ => throw StateError('Unexpected call: ${call.method}'),
        };
      });
      final api = _AssistantApi();
      await _mount(tester, api);
      await tester.tap(find.byTooltip('Dictate on device'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(calls, ['available', 'start', 'cancel']);
      words.complete('Do not use');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(api.prompts, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
