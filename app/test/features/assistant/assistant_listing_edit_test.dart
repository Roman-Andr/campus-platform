import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_view.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/application/my_listings.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart' show apiOverrides, transparentPng;
import '../listings/fixtures.dart';

const _preview = {
  'before': {'title': 'Old lamp', 'description': 'Pick up any time'},
  'after': {'title': 'Desk lamp', 'description': 'Pick up after 18:00'},
};

const _card = {
  'id': 'edit-1',
  'operation': 'edit_own_listing_text',
  'label': 'Edit my listing',
  'target_id': 'listing-1',
  'target_label': 'Old lamp',
  'consequence': 'Only title and description change',
  'state': 'proposed',
  'expires_at': '2099-12-03T10:10:00Z',
};

Map<String, Object?> _historyPage(List<Map<String, Object?>> actions) => {
  'items': [
    {
      'id': 'exchange-1',
      'created_at': '2026-12-03T10:00:00Z',
      'prompt': 'Edit my listing',
      'answer': 'Review the proposed edit',
      'tokens': 12,
      'listing_ids': <String>[],
      'read_calls': <String>[],
      'actions': actions,
    },
  ],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
};

FakeHttpAdapter _history({required bool includePreview}) => FakeHttpAdapter()
  ..reply(
    200,
    _historyPage([
      {
        ..._card,
        'parameters': {if (includePreview) 'listing_edit': _preview},
      },
    ]),
  );

Widget _screen(FakeHttpAdapter adapter, {String? conversationId}) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return ProviderScope(
    overrides: [
      assistantApiProvider.overrideWithValue(
        AssistantApi(CampusApi(dio).assistant),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: AssistantScreen(conversationId: conversationId),
    ),
  );
}

// Keep both subscriptions alive behind the assistant route.
class _ListingViews extends ConsumerWidget {
  const _ListingViews();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = ref
        .watch(myListingsProvider(MySection.active))
        .value
        ?.page
        .items
        .single;
    final photos = ref.watch(listingPhotosProvider('listing-1')).value;
    return Scaffold(
      body: Column(
        children: [
          Text('Mine: ${listing?.title} / ${listing?.previewFileId}'),
          Text('Photos: ${photos?.map((p) => p.id).join()}'),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AssistantScreen(conversationId: 'thread'),
              ),
            ),
            child: const Text('Open assistant'),
          ),
        ],
      ),
    );
  }
}

void main() {
  for (final attachment in [false, true]) {
    testWidgets(
      attachment
          ? 'completed attachment refreshes the open empty gallery and cover'
          : 'applied edit refreshes the open list title',
      (tester) async {
        var edited = false;
        var attached = false;
        var confirmed = false;
        const photo = {
          'id': 'file-1',
          'url': 'https://example.invalid/photo',
          'preview_url': 'https://example.invalid/preview',
          'expires_at': '2099-12-03T10:10:00Z',
        };
        Map<String, Object?> edit() => {
          ..._card,
          'state': edited ? 'executed' : 'proposed',
          'parameters': {'listing_edit': _preview},
        };
        Map<String, Object?> attach() => {
          ..._card,
          'id': 'attach-1',
          'operation': 'attach_assistant_photo',
          'state': attached
              ? 'executed'
              : confirmed
              ? 'confirmed'
              : 'proposed',
          'parameters': {'photo_id': 'photo-1'},
        };
        final adapter = FakeHttpAdapter()
          ..route((request) {
            if (request.path.endsWith('/mine')) {
              return jsonBody(
                200,
                pageJson([
                  {
                    ...listingJson(previewFileId: attached ? 'file-1' : null),
                    'title': edited ? 'Desk lamp' : 'Old lamp',
                  },
                ]),
              );
            }
            if (request.path.endsWith('/confirm-listing-edit')) {
              edited = true;
              return jsonBody(200, edit());
            }
            if (request.path.endsWith('/photo-1')) return jsonBody(200, photo);
            if (request.path.endsWith('/confirm-photo')) {
              confirmed = true;
              return jsonBody(200, attach());
            }
            return jsonBody(
              200,
              _historyPage([attachment ? attach() : edit()]),
            );
          });
        final dio = Dio()..httpClientAdapter = adapter;
        addTearDown(() => dio.close(force: true));
        await tester.pumpWidget(
          ProviderScope(
            overrides: apiOverrides(
              overrides: [
                campusApiProvider.overrideWithValue(CampusApi(dio)),
                assistantPhotoImageProvider.overrideWithValue(
                  (_) => MemoryImage(transparentPng),
                ),
              ],
            ),
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale('en'),
              home: _ListingViews(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Mine: Old lamp / null'), findsOneWidget);
        expect(find.text('Photos: '), findsOneWidget);
        Future<void> tap(String label) async {
          final button = find.text(label);
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        if (attachment) {
          await tester.runAsync(
            () => precacheImage(
              MemoryImage(transparentPng),
              tester.element(find.text('Open assistant')),
            ),
          );
        }
        await tap('Open assistant');
        if (attachment) {
          await tap('Confirm');
          expect(find.text('Check status'), findsOneWidget);
          attached = true;
          adapter.photos = {
            'items': [photo],
          };
          await tap('Check status');
        } else {
          await tap('Apply edit');
        }
        expect(find.text('Completed'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        if (attachment) {
          expect(find.text('Photos: file-1'), findsOneWidget);
          expect(find.text('Mine: Old lamp / file-1'), findsOneWidget);
        } else {
          expect(find.text('Mine: Desk lamp / null'), findsOneWidget);
        }
      },
    );
  }

  testWidgets('shows exact before and after then uses dedicated confirmation', (
    tester,
  ) async {
    final adapter = _history(includePreview: true)
      ..reply(200, {
        ..._card,
        'state': 'executed',
        'parameters': {'listing_edit': _preview},
      });
    await tester.pumpWidget(_screen(adapter, conversationId: 'active-thread'));
    await tester.pumpAndSettle();
    expect(find.text('Before'), findsNWidgets(2));
    expect(find.text('After'), findsNWidgets(2));
    expect(find.text('Old lamp'), findsNWidgets(2));
    expect(find.text('Desk lamp'), findsOneWidget);
    expect(find.text('Pick up any time'), findsOneWidget);
    expect(find.text('Pick up after 18:00'), findsOneWidget);
    expect(adapter.sent.where((request) => request.method == 'POST'), isEmpty);
    await tester.ensureVisible(find.text('Apply edit'));
    await tester.tap(find.text('Apply edit'));
    await tester.pumpAndSettle();

    final post = adapter.sent.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(post.path, endsWith('/actions/edit-1/confirm-listing-edit'));
    expect(post.query['conversation_id'], 'active-thread');
    expect(post.data, isNull);
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets('cannot confirm when the before-and-after preview is absent', (
    tester,
  ) async {
    final adapter = _history(includePreview: false);
    await tester.pumpWidget(_screen(adapter));
    await tester.pumpAndSettle();

    final apply = find.widgetWithText(FilledButton, 'Apply edit');
    await tester.ensureVisible(apply);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(adapter.sent.where((request) => request.method == 'POST'), isEmpty);
  });
}
