import 'dart:async';
import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/design_system/components/components.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_image.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/presentation/create_listing_screen.dart';
import 'package:campus/src/features/listings/presentation/help_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart' show InMemoryItemDraftStore;
import '../listings/fixtures.dart';

const _conversation = 'named-gallery-thread';
const _before = ['first', 'second', 'third'];
const _after = ['second', 'first'];
const _card = {
  'id': 'gallery-card',
  'operation': 'edit_own_listing_gallery',
  'label': 'Edit my listing photos',
  'target_id': 'my-listing',
  'target_label': 'My lamp',
  'consequence': 'Choose the photos yourself',
  'state': 'proposed',
  'expires_at': '2099-02-01T00:00:00Z',
};

Map<String, Object?> _parameters({List<String>? after}) => {
  'gallery': {'before': _before, 'after': ?after},
};

FakeHttpAdapter _history() => FakeHttpAdapter()
  ..reply(200, {
    'conversation_id': _conversation,
    'items': [
      {
        'id': 'turn-1',
        'created_at': '2026-12-03T10:00:00Z',
        'prompt': 'Change the cover',
        'answer': 'Please choose the photo',
        'tokens': 12,
        'listing_ids': <String>[],
        'read_calls': <String>[],
        'actions': [
          {..._card, 'parameters': _parameters()},
        ],
      },
    ],
    'next_page': null,
    'provider_consent_required': false,
    'message_max_chars': 2000,
  });

class _TestStatus extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;

  void signedOut() =>
      state = const AsyncData(AuthenticationStatus.unauthenticated);
}

Widget _screen(
  FakeHttpAdapter adapter,
  List<String> current, {
  Future<String> Function()? signature,
  AuthStorage? storage,
  _TestStatus? auth,
  bool editorHarness = false,
  String galleryListing = 'my-listing',
  UserOutput? editorViewer,
  Widget? home,
}) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return ProviderScope(
    overrides: [
      if (storage != null) authStorageProvider.overrideWithValue(storage),
      if (auth != null) authStatusProvider.overrideWith(() => auth),
      campusApiProvider.overrideWithValue(CampusApi(dio)),
      if (editorViewer != null)
        myProfileProvider.overrideWithBuild((_, _) => editorViewer),
      if (editorHarness) ...[
        itemDraftSessionProvider.overrideWith((_, _) => ('synthetic', null)),
        itemDraftStoreProvider.overrideWithValue(InMemoryItemDraftStore()),
      ],
      listingPhotosProvider(galleryListing).overrideWith((_) async {
        final token = await signature?.call();
        return [
          for (final id in current)
            PhotoOutput(
              id: id,
              url: 'https://example.invalid/$id',
              previewUrl: 'https://example.invalid/$id/preview?token=$token',
              expiresAt: DateTime.utc(2099),
            ),
        ];
      }),
      photoImageProvider.overrideWithValue(
        (url, {required cacheKey}) => MemoryImage(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAIAAADZSiLoAAAAEElEQVR4nGP8zwAFTAyYLAAdWwEFNX6VDAAAAABJRU5ErkJggg==',
          ),
        ),
      ),
    ],
    child: MaterialApp(
      theme: editorHarness
          ? CampusTheme.build(PaletteId.sky, Brightness.light)
          : null,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: home ?? const AssistantScreen(conversationId: _conversation),
    ),
  );
}

Future<void> _untilVisible(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 100 && target.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(target, findsOneWidget);
  await tester.pumpAndSettle();
}

FakeHttpAdapter _executedDraft({
  String operation = assistantGiveawayPhotoDraftOperation,
  String id = 'exact-giveaway-draft',
  int? listingVersion,
}) => FakeHttpAdapter()
  ..reply(200, {
    'conversation_id': _conversation,
    'items': [
      {
        'id': 'draft-turn',
        'created_at': '2026-12-03T10:00:00Z',
        'prompt': 'Use a photo for a new giveaway',
        'answer': 'The private draft is ready.',
        'tokens': 12,
        'listing_ids': <String>[],
        'read_calls': <String>[],
        'actions': [
          {
            ..._card,
            'id': 'draft-action',
            'operation': operation,
            'target_id': id,
            'target_label': 'A private giveaway',
            'state': 'executed',
            'parameters': {
              'text': 'Private proposal',
              'listing_version': ?listingVersion,
            },
          },
        ],
      },
    ],
    'next_page': null,
    'provider_consent_required': false,
    'message_max_chars': 2000,
  });

void main() {
  testWidgets('own Help draft opens outside assistant history', (tester) async {
    const id = 'my-private-help';
    final draft = {
      ...listingJson(id: id, status: 'draft', kind: 'help'),
      'version': 4,
      'preview_url': 'https://example.invalid/draft-preview',
    };
    final viewer = {...userJson, ...filledProfileJson};
    final api = FakeHttpAdapter(me: viewer)..reply(200, draft);
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    await storage.write(const AuthToken(accessToken: 'draft-owner'));
    await tester.pumpWidget(
      _screen(
        api,
        ['confirmed-photo'],
        storage: storage,
        auth: _TestStatus(),
        editorHarness: true,
        editorViewer: UserOutput.fromJson(viewer),
        galleryListing: id,
        home: Scaffold(
          body: HelpDraftOwnerActions(listing: ListingOutput.fromJson(draft)),
        ),
      ),
    );
    await tester.tap(find.text('Edit draft'));
    await _untilVisible(tester, find.byType(CreateHelpScreen));
    expect(find.byKey(const Key('listing-gallery')), findsOneWidget);
    expect(api.sent.map((call) => call.method), ['GET', 'GET', 'GET']);
    expect(api.sent.map((call) => call.path), [
      '/api/v1/me',
      '/api/v1/listings/$id',
      '/api/v1/listings/categories',
    ]);
  });

  for (final version in [2, 3]) {
    testWidgets(
      'Help photo draft checks exact version before opening ($version)',
      (tester) async {
        const id = 'exact-help-draft';
        final api =
            _executedDraft(
                operation: assistantHelpPhotoDraftOperation,
                id: id,
                listingVersion: 2,
              )
              ..reply(200, {
                ...listingJson(id: id, status: 'draft', kind: 'help'),
                'version': version,
              })
              ..reply(200, {
                ...listingJson(id: id, kind: 'help'),
                'version': 3,
              });
        final storage = AuthStorage(campusSecureStorage, isWeb: true);
        await storage.write(const AuthToken(accessToken: 'help-account-a'));
        final auth = _TestStatus();
        await tester.pumpWidget(
          _screen(
            api,
            ['confirmed-photo'],
            galleryListing: id,
            editorViewer: UserOutput.fromJson({
              ...userJson,
              ...filledProfileJson,
            }),
            storage: storage,
            auth: auth,
            editorHarness: true,
          ),
        );
        final open = find.text('Open private draft');
        await _untilVisible(tester, open);
        await Scrollable.ensureVisible(tester.element(open), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(open.hitTestable());
        if (version != 2) {
          await _untilVisible(
            tester,
            find.text('This private draft is no longer available.'),
          );
          expect(find.byType(CreateHelpScreen), findsNothing);
          expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
          return;
        }
        final editor = find.byType(CreateHelpScreen);
        await _untilVisible(tester, editor);
        expect(find.byKey(const Key('listing-gallery')), findsOneWidget);
        expect(find.byKey(const Key('help-deadline')), findsOneWidget);
        expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
        final publish = find.byKey(const Key('help-publish'));
        await Scrollable.ensureVisible(tester.element(publish), alignment: 0.5);
        await tester.pumpAndSettle();
        expect(tester.widget<BusyAction>(publish).onPressed, isNotNull);
        await tester.tap(publish.hitTestable());
        await tester.pumpAndSettle();
        final sent = api.sent.singleWhere((call) => call.method == 'POST');
        expect(sent.path, '/api/v1/listings/$id/publish-help-draft');
        expect(sent.json['version'], 2);
        expect(sent.json['actual_until'], isNotNull);
        expect(sent.headers['Idempotency-Key'], isNotEmpty);
      },
    );
  }

  for (final (status, author, kind) in [
    ('draft', null, 'giveaway'),
    ('active', null, 'giveaway'),
    ('draft', 'another-user', 'giveaway'),
    ('draft', null, 'help'),
  ]) {
    testWidgets(
      'draft editor validates fresh listing ($status/$author/$kind)',
      (tester) async {
        final api = _executedDraft()
          ..reply(
            200,
            listingJson(
              id: 'exact-giveaway-draft',
              author: author,
              status: status,
              kind: kind,
            ),
          );
        final storage = AuthStorage(campusSecureStorage, isWeb: true);
        await storage.write(const AuthToken(accessToken: 'draft-account-a'));
        final auth = _TestStatus();
        await tester.pumpWidget(
          _screen(
            api,
            _before,
            storage: storage,
            auth: auth,
            editorHarness: true,
          ),
        );
        final open = find.text('Open private draft');
        await _untilVisible(tester, open);
        expect(find.byType(CreateListingScreen), findsNothing);
        expect(
          api.sent.where((call) => call.path.endsWith('/exact-giveaway-draft')),
          isEmpty,
        );
        await Scrollable.ensureVisible(tester.element(open), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(open.hitTestable());
        final accepts =
            status == 'draft' && author == null && kind == 'giveaway';
        if (!accepts) {
          await _untilVisible(
            tester,
            find.text('This private draft is no longer available.'),
          );
          expect(find.byType(CreateListingScreen), findsNothing);
        } else {
          final editor = find.byType(CreateListingScreen);
          // The actual editor may still be loading its own draft storage.
          for (var i = 0; i < 50 && editor.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(
            tester.widget<CreateListingScreen>(editor).initial?.id,
            'exact-giveaway-draft',
          );
          await storage.write(const AuthToken(accessToken: 'draft-account-b'));
          auth.signedOut();
          await tester.pump(const Duration(milliseconds: 350));
          expect(editor, findsNothing);
        }
        expect(
          api.sent.where(
            (call) => call.path == '/api/v1/listings/exact-giveaway-draft',
          ),
          hasLength(1),
        );
        expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
      },
    );
  }

  testWidgets('account change dismisses the private gallery without posting', (
    tester,
  ) async {
    final api = _history();
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    await storage.write(const AuthToken(accessToken: 'gallery-account-a'));
    final auth = _TestStatus();
    await tester.pumpWidget(
      _screen(api, _before, storage: storage, auth: auth),
    );
    final choose = find.text('Choose photos');
    await _untilVisible(tester, choose);
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('second')), findsOneWidget);
    await storage.write(const AuthToken(accessToken: 'gallery-account-b'));
    auth.signedOut();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('second')), findsNothing);
    expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
  });

  testWidgets('choose actual thumbnails, review sealed order, then confirm', (
    tester,
  ) async {
    final api = _history()
      ..reply(200, {..._card, 'parameters': _parameters(after: _after)})
      ..reply(200, {
        ..._card,
        'parameters': _parameters(after: _after),
        'state': 'executed',
      });
    await tester.pumpWidget(_screen(api, _before));

    final choose = find.text('Choose photos');
    await _untilVisible(tester, choose);
    expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
    expect(find.text('Apply gallery changes'), findsNothing);
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();

    final second = find.byKey(const ValueKey('second'));
    final setCover = find.descendant(
      of: second,
      matching: find.byTooltip('Set as cover'),
    );
    await tester.ensureVisible(setCover);
    await tester.tap(setCover);
    await tester.pumpAndSettle();
    final detach = find.descendant(
      of: find.byKey(const ValueKey('third')),
      matching: find.byTooltip('Detach from listing'),
    );
    await tester.ensureVisible(detach);
    await tester.tap(detach);
    await tester.pumpAndSettle();
    expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
    final review = find.text('Review gallery changes');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();

    final selection = api.sent.singleWhere((call) => call.method == 'POST');
    expect(selection.path, endsWith('/actions/gallery-card/gallery-selection'));
    expect(selection.json, {'file_ids': _after});
    expect(selection.query['conversation_id'], _conversation);
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);

    final apply = find.text('Apply gallery changes');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    final confirm = api.sent.where((call) => call.method == 'POST').last;
    expect(
      confirm.path,
      endsWith('/actions/gallery-card/confirm-gallery-edit'),
    );
    expect(confirm.data, isNull);
    expect(confirm.query['conversation_id'], _conversation);
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets(
    'renewing signed URLs keeps the open selection and posts it once',
    (tester) async {
      final api = _history()
        ..reply(200, {..._card, 'parameters': _parameters(after: _after)});
      final renewal = Completer<String>();
      var first = true;
      await tester.pumpWidget(
        _screen(
          api,
          _before,
          signature: () async {
            if (!first) return renewal.future;
            first = false;
            return 'old';
          },
        ),
      );
      final choose = find.text('Choose photos');
      await _untilVisible(tester, choose);
      final container = ProviderScope.containerOf(
        tester.element(choose),
        listen: false,
      );
      await tester.ensureVisible(choose);
      await tester.tap(choose);
      await tester.pumpAndSettle();
      for (final (id, label) in [
        ('second', 'Set as cover'),
        ('third', 'Detach from listing'),
      ]) {
        final button = find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byTooltip(label),
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      final photos = listingPhotosProvider('my-listing');
      container.invalidate(photos);
      await tester.pump();
      await tester.pump();
      expect(container.read(photos).isLoading, isTrue);
      renewal.complete('new');
      await tester.pump();
      await tester.pump();
      expect(
        container.read(photos).requireValue.first.previewUrl,
        endsWith('token=new'),
      );
      final review = find.text('Review gallery changes');
      await tester.ensureVisible(review);
      await tester.tap(review);
      await _untilVisible(tester, find.text('Apply gallery changes'));
      final selection = api.sent.singleWhere((call) => call.method == 'POST');
      expect(
        selection.path,
        endsWith('/actions/gallery-card/gallery-selection'),
      );
      expect(selection.json, {'file_ids': _after});
    },
  );

  testWidgets('never substitutes thumbnails from a different live order', (
    tester,
  ) async {
    final api = _history();
    await tester.pumpWidget(_screen(api, _before.reversed.toList()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Photos unavailable or changed'),
      findsOneWidget,
    );
    expect(find.text('Choose photos'), findsNothing);
    expect(find.text('Confirm'), findsNothing);
    expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
  });
}
