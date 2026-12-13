import 'dart:async';

import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:clock/clock.dart';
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
  'listing_preview': _preview,
};
const _preview = {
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
};

const _giveaways = '/api/v1/listings/giveaways';
final _deadline = DateTime.utc(2026, 12, 13, 12, 30);

FakeHttpAdapter _backend({bool food = false}) {
  final card = {
    ..._card,
    if (food)
      'listing_preview': {
        ..._preview,
        'title': 'Apples',
        'category_id': 'category-food',
        'category_name': 'Food',
        'deadline': _deadline.toIso8601String(),
      },
  };
  return FakeHttpAdapter()..route((options) {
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
            'actions': [card],
          },
        ],
        'next_page': null,
        'provider_consent_required': false,
        'message_max_chars': 2000,
      });
    }
    if (options.path.endsWith('/actions/$_actionId/confirm')) {
      return jsonBody(200, {
        ...card,
        'target_id': 'published-id',
        'state': 'executed',
      });
    }
    if (options.path.endsWith('/actions/$_actionId/reject')) {
      return jsonBody(200, {...card, 'state': 'rejected'});
    }
    if (options.path == _giveaways) return jsonBody(201, listingJson());
    return jsonBody(200, const {'items': <Object?>[]});
  });
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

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
  testWidgets('food preview warns before assistant confirmation', (
    tester,
  ) async {
    final adapter = _backend(food: true);
    await _open(tester, adapter);
    expect(find.text('Category: Food'), findsOneWidget);
    expect(
      find.textContaining('Campus does not check food quality'),
      findsOneWidget,
    );
    expect(adapter.sent.where((r) => r.path.contains('/actions/')), isEmpty);
    await _tap(tester, find.widgetWithText(FilledButton, 'Publish'));
    expect(
      adapter.sent.where((r) => r.path.endsWith('/confirm')),
      hasLength(1),
    );
  });

  for (final expired in [false, true]) {
    testWidgets(
      expired
          ? 'expired food needs an explicit replacement'
          : 'delayed publication keeps the assistant food deadline',
      (tester) async {
        var now = _deadline.subtract(const Duration(minutes: 30));
        await withClock(Clock(() => now), () async {
          final adapter = _backend(food: true)
            ..categories = {
              'items': [
                {
                  'id': 'category-food',
                  'code': 'food',
                  'name': 'Food',
                  'food_lifetime_minutes': 90,
                },
              ],
            };
          final drafts = InMemoryItemDraftStore();
          await _open(tester, adapter, drafts: drafts);
          await _tap(tester, find.widgetWithText(TextButton, 'Edit'));
          expect(find.text('Food available for 30 min'), findsOneWidget);
          await tester.enterText(
            find.byKey(const Key('listing-title')),
            'Green apples',
          );
          await tester.pumpAndSettle();
          final saved = await drafts.load(
            'test-session-cache',
            'giveaway/assistant/$_actionId',
          );
          expect(saved?.form['foodExpiresAt'], _deadline.toIso8601String());
          await _tap(tester, find.byKey(const Key('food-warning')));
          now = expired ? _deadline : now.add(const Duration(minutes: 20));
          final publish = find.widgetWithText(FilledButton, 'Publish');
          await _tap(tester, publish);
          final sent = adapter.sent.where((r) => r.path == _giveaways);
          if (expired) {
            expect(sent, isEmpty);
            expect(
              find.text('Enter a whole number from 1 to 90.'),
              findsOneWidget,
            );
            final lifetime = find.byKey(const Key('food-lifetime'));
            await tester.ensureVisible(lifetime);
            await tester.enterText(lifetime, '15');
            await _tap(tester, publish);
          }
          expect(
            DateTime.parse(sent.single.json['food_expires_at']! as String),
            expired ? now.add(const Duration(minutes: 15)) : _deadline,
          );
        });
      },
    );
  }

  testWidgets(
    'preview shows the publication and sends only on the Publish button',
    (tester) async {
      final adapter = _backend();
      await _open(tester, adapter);
      expect(find.text('A desk lamp'), findsOneWidget);
      expect(find.text('Pickup at the library'), findsOneWidget);
      expect(find.text('Category: Items'), findsOneWidget);
      expect(
        find.textContaining('Campus does not check food quality'),
        findsNothing,
      );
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
