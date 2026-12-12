import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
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

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
};

class _StarterApi implements AssistantApi {
  _StarterApi({this.providerConsentRequired = false});

  final bool providerConsentRequired;
  Completer<void>? delayHistory;
  final prompts = <String>[];

  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) async {
    await delayHistory?.future;
    return AssistantHistory.fromJson({
      ..._history,
      'provider_consent_required': providerConsentRequired,
    });
  }

  @override
  Stream<AssistantUpdate> send(
    String text,
    String key,
    CancelToken cancel, {
    List<String> photoIds = const [],
    String? conversationId,
  }) {
    prompts.add(text);
    return Stream.value(
      AssistantDone(
        AssistantExchange.fromJson({
          'id': 'exchange-1',
          'created_at': '2026-12-03T10:00:00Z',
          'prompt': text,
          'answer': 'A reply',
          'tokens': 32,
          'listing_ids': <String>[],
          'read_calls': <String>[],
        }),
      ),
    );
  }

  @override
  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => throw UnimplementedError();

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
  _StarterApi api, {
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
        theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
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

void main() {
  testWidgets('starters fill an editable draft without sending or replacing', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api);
    final field = find.byType(TextField);
    final composer = tester.widget<TextField>(field).controller!;
    final starters = find.byType(ActionChip);
    expect(starters, findsNWidgets(4));
    expect(
      find.widgetWithText(ActionChip, "What's happening on campus today?"),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(ActionChip, 'Find a free study room'),
      findsOneWidget,
    );

    await tester.enterText(field, 'My draft');
    await tester.pump();
    expect(
      tester.widgetList<ActionChip>(starters).map((chip) => chip.onPressed),
      everyElement(isNull),
    );
    await tester.tap(find.widgetWithText(ActionChip, 'Show my bookings'));
    expect(composer.text, 'My draft');
    expect(api.prompts, isEmpty);

    await tester.enterText(field, '');
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, 'Show my bookings'));
    await tester.pump();
    expect(composer.text, 'Show my bookings');
    expect(composer.selection, const TextSelection.collapsed(offset: 16));
    expect(api.prompts, isEmpty);
    await tester.enterText(field, 'Show my bookings for today');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(api.prompts, ['Show my bookings for today']);
    expect(starters, findsNothing);
  });

  testWidgets(
    'Russian starters expose a label and support keyboard activation',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final api = _StarterApi();
      await _mount(tester, api, locale: const Locale('ru'));
      expect(
        find.widgetWithText(ActionChip, 'Что сегодня в кампусе?'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(ActionChip, 'Покажи мои брони'),
        findsOneWidget,
      );
      const label = 'Найди свободную аудиторию';
      expect(find.bySemanticsLabel(label), findsWidgets);
      Focus.of(tester.element(find.text(label))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      final composer = tester
          .widget<TextField>(find.byType(TextField))
          .controller!;
      expect(composer.text, 'Найди свободную аудиторию');
      semantics.dispose();
      expect(api.prompts, isEmpty);
    },
  );

  testWidgets('starters stay unavailable offline and without consent', (
    tester,
  ) async {
    final offline = _StarterApi();
    await _mount(tester, offline, online: false);
    expect(find.byType(ActionChip), findsNothing);
    expect(offline.prompts, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    final noConsent = _StarterApi(providerConsentRequired: true);
    await _mount(tester, noConsent);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(noConsent.prompts, isEmpty);
  });

  testWidgets('starters disappear while the empty history is refreshing', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api);
    expect(find.byType(ActionChip), findsNWidgets(4));

    final pending = Completer<void>();
    api.delayHistory = pending;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending.complete();
    await refresh;
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(4));
    expect(api.prompts, isEmpty);
  });
}
