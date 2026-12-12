import 'dart:async';

import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/fixtures.dart';

const _actionId = '01890a5d-ac96-774b-bcce-b302099a8057';
const _card = {
  'id': _actionId,
  'operation': 'publish_giveaway',
  'label': 'Publish a giveaway',
  'consequence': 'Visible to the selected audience.',
  'target_id': _actionId,
  'target_label': 'A desk lamp',
  'parameters': <String, Object?>{},
  'state': 'proposed',
  'expires_at': '2099-12-03T10:10:00Z',
  'listing_preview': {
    'kind': 'giveaway',
    'title': 'A desk lamp',
    'description': 'Pickup at the library',
    'visibility': 'city',
    'audience': 'students',
    'category_id': 'category-items',
    'category_name': 'Items',
    'area_id': 'city-id',
    'area_name': 'Test campus',
    'timezone': 'Europe/Moscow',
  },
};

FakeHttpAdapter _backend() => FakeHttpAdapter()
  ..route((options) {
    if (options.path.endsWith('/token/refresh')) {
      return jsonBody(200, tokensJson(1));
    }
    if (options.path.endsWith('/assistant/messages')) {
      return jsonBody(200, {
        'items': [
          {
            'id': 'exchange-1',
            'created_at': '2026-12-03T10:00:00Z',
            'prompt': 'Publish a giveaway',
            'answer': 'Here is your preview',
            'tokens': 0,
            'listing_ids': <String>[],
            'read_calls': <String>[],
            'actions': [_card],
          },
        ],
        'next_page': null,
        'provider_consent_required': false,
        'message_max_chars': 2000,
      });
    }
    if (options.path.endsWith('/actions/$_actionId/confirm')) {
      return jsonBody(200, {
        ..._card,
        'target_id': 'published-id',
        'state': 'executed',
      });
    }
    if (options.path.endsWith('/actions/$_actionId/reject')) {
      return jsonBody(200, {..._card, 'state': 'rejected'});
    }
    return jsonBody(200, const {'items': <Object?>[]});
  });

Future<void> _open(
  WidgetTester tester,
  FakeHttpAdapter adapter, {
  InMemoryItemDraftStore? drafts,
}) async {
  tester.platformDispatcher.localesTestValue = const [Locale('en')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(),
    adapter: adapter,
    overrides: [
      if (drafts != null) itemDraftStoreProvider.overrideWithValue(drafts),
    ],
  );
  unawaited(container.read(appRouterProvider).push<void>(AppRoutes.assistant));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'preview shows the publication and sends only on the Publish button',
    (tester) async {
      final adapter = _backend();
      await _open(tester, adapter);
      expect(find.text('A desk lamp'), findsOneWidget);
      expect(find.text('Pickup at the library'), findsOneWidget);
      expect(find.text('Category: Items'), findsOneWidget);
      expect(find.textContaining('Test campus'), findsOneWidget);
      expect(
        adapter.sent.where((request) => request.path.contains('/actions/')),
        isEmpty,
      );
      final publish = find.widgetWithText(FilledButton, 'Publish');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      expect(
        adapter.sent.where(
          (request) => request.path.endsWith('/actions/$_actionId/confirm'),
        ),
        hasLength(1),
      );
      expect(find.text('Open listing'), findsOneWidget);
      expect(publish, findsNothing);
    },
  );

  testWidgets('Edit rejects the action and opens an isolated ordinary editor', (
    tester,
  ) async {
    final adapter = _backend();
    final drafts = InMemoryItemDraftStore();
    await drafts.save(
      'test-session-cache',
      'giveaway',
      const ItemDraft({'title': 'My other saved draft'}, []),
    );
    await _open(tester, adapter, drafts: drafts);
    final edit = find.widgetWithText(TextButton, 'Edit');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final title = tester.widget<TextFormField>(
      find.byKey(const Key('listing-title')),
    );
    final description = tester.widget<TextFormField>(
      find.byKey(const Key('listing-description')),
    );
    expect(title.controller?.text, 'A desk lamp');
    expect(description.controller?.text, 'Pickup at the library');
    expect(
      adapter.sent
          .where((request) => request.path.contains('/actions/'))
          .map((r) => r.path),
      ['/api/v1/me/assistant/actions/$_actionId/reject'],
    );
    expect(
      (await drafts.load('test-session-cache', 'giveaway'))?.form['title'],
      'My other saved draft',
    );
  });
}
