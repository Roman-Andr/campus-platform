import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_pins_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _pin = {
  'turn_id': 'middle',
  'part': 'answer',
  'pinned_at': '2026-12-12T11:00:00Z',
  'preview': 'Pinned reply preview',
};

Map<String, Object?> _history(
  String id,
  String reply, {
  String? next,
  bool pinned = true,
}) => {
  'items': [
    {
      'id': id,
      'created_at': '2026-12-12T10:00:00Z',
      'prompt': 'Prompt for $id',
      'answer': reply,
      'tokens': 7,
      'listing_ids': <String>[],
      'read_calls': <String>[],
    },
  ],
  'next_page': next,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'conversation_id': 'owned-thread',
  'conversation_title': 'Planning',
  'pins': {
    'items': [if (pinned) _pin],
    'limit': 5,
  },
};

void main() {
  testWidgets(
    'jumps to the original pin and pages older without another anchor',
    (tester) async {
      final adapter = FakeHttpAdapter();
      adapter.reply(200, _history('newest', 'Recent answer'));
      adapter.reply(
        200,
        _history('middle', 'Original pinned answer', next: 'older'),
      );
      adapter.reply(200, _history('oldest', 'Earlier answer'));
      adapter.reply(200, {'items': <Object?>[], 'limit': 5});
      adapter.reply(200, _history('newest', 'Recent answer', pinned: false));
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final client = CampusApi(dio).assistant;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assistantApiProvider.overrideWithValue(AssistantApi(client)),
            assistantPinsApiProvider.overrideWithValue(
              AssistantPinsApi(client),
            ),
            networkStatusProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const AssistantScreen(conversationId: 'owned-thread'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recent answer'), findsOneWidget);
      await tester.tap(find.text('Pinned messages (1/5)'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(
          PopupMenuItem<AssistantPin>,
          'Pinned reply preview',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original pinned answer'), findsOneWidget);
      expect(find.text('Recent answer'), findsNothing);
      expect(adapter.sent[1].query['anchor'], 'middle');
      expect(adapter.sent[1].query['conversation_id'], 'owned-thread');
      final loadOlder = find.widgetWithText(TextButton, 'Earlier messages');
      await tester.ensureVisible(loadOlder);
      await tester.tap(loadOlder);
      await tester.pumpAndSettle();
      expect(find.text('Earlier answer'), findsOneWidget);
      expect(adapter.sent[2].query['cursor'], 'older');
      expect(adapter.sent[2].query['anchor'], isNull);
      final unpin = find.byTooltip('Unpin message');
      await tester.ensureVisible(unpin);
      await tester.tap(unpin);
      await tester.pumpAndSettle();
      expect(adapter.sent[3].method, 'DELETE');
      expect(adapter.sent[3].path, endsWith('/pins/middle/answer'));
      expect(find.text('Pinned messages (1/5)'), findsNothing);
      await tester.tap(find.text('Back to latest messages'));
      await tester.pumpAndSettle();
      expect(find.text('Recent answer'), findsOneWidget);
      expect(find.text('Back to latest messages'), findsNothing);
    },
  );
}
