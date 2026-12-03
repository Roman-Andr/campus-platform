import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_en.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_ru.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/domain/help.dart';
import 'package:campus/src/features/listings/domain/lost_and_found.dart';
import 'package:campus/src/features/listings/presentation/listing_photos.dart';
import 'package:campus/src/features/qr/domain/qr_availability.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'help_fixtures.dart';
import 'help_widget_test.dart' show english, helpServer, tallScreen, tapVisible;

Map<String, Object?> notice({
  String? author,
  String direction = 'found',
  bool document = false,
}) => {
  ...listingJson(kind: lostAndFoundKind, author: author),
  'title': document ? 'Passport' : 'Wool scarf',
  'description': document ? 'Main library' : 'Grey wool with a fringe',
  'lost_and_found_details': {
    'direction': direction,
    'category': document ? 'document' : 'item',
    'place': 'Main library',
    'occurred_on': '2026-01-01',
    if (document) 'document_type': 'passport',
  },
};

void main() {
  test('document type and response labels use the current locale', () {
    final listing = ListingOutput.fromJson(notice(document: true));
    final en = AppLocalizationsEn();
    final ru = AppLocalizationsRu();
    expect(listingDisplayTitle(en, listing), 'Passport');
    expect(listingDisplayTitle(ru, listing), 'Паспорт');
    expect(
      lostAndFoundResponseLabel(ru, LostAndFoundDirection.found),
      'Это моё',
    );
    expect(
      lostAndFoundResponseLabel(ru, LostAndFoundDirection.lost),
      'Я нашёл',
    );
  });

  test('pending claims block duplicates and a selected claim can use QR', () {
    final listing = ListingOutput.fromJson(notice(author: 'author'));
    final pending = InteractionOutput.fromJson(helpInteractionJson());
    final accepted = InteractionOutput.fromJson(
      helpInteractionJson(status: 'accepted', executor: true),
    );
    expect(helpCanRespond(listing, 'author', []), isFalse);
    expect(helpCanRespond(listing, 'claimant', []), isTrue);
    expect(helpCanRespond(listing, 'claimant', [pending]), isFalse);
    expect(
      qrInteractionState(lostAndFoundKind, accepted),
      QrInteractionState.available,
    );
  });

  testWidgets('document publication omits photos and free-text details', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final item = notice(document: true, direction: 'lost');
    final server = FakeHttpAdapter(feed: pageJson([item]))
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path.endsWith('/interactions')) {
          return jsonBody(200, pageJson([]));
        }
        if (options.path.endsWith('/lost-and-found')) {
          return jsonBody(201, item);
        }
        return jsonBody(200, item);
      });
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tapVisible(tester, find.byKey(const Key('shell-create')));
    await tapVisible(
      tester,
      find.byKey(const Key('create-/lost-and-found/new')),
    );
    expect(find.byType(ListingPhotosField), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('lost-found-category')));
    await tapVisible(tester, find.text('Document').last);
    expect(find.byType(ListingPhotosField), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Description'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Place'),
      'Main library',
    );
    await tapVisible(tester, find.byKey(const Key('lost-found-publish')));
    final sent = server.sent.singleWhere(
      (request) =>
          request.method == 'POST' && request.path.endsWith('/lost-and-found'),
    );
    expect(sent.json['direction'], 'lost');
    expect(sent.json['document_type'], 'student_id');
    expect(sent.json['place'], 'Main library');
    expect(
      sent.json.keys.toSet().intersection({
        'photo_ids',
        'title',
        'description',
      }),
      isEmpty,
    );
    expect(sent.headers['Idempotency-Key'], isNotEmpty);
    expect(find.text('Passport'), findsWidgets);
    expect(find.byType(ListingGallery), findsNothing);
  });

  testWidgets('claim requires a description and sends it privately', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final server = helpServer(listing: notice(author: 'someone-else'));
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    unawaited(
      container.read(appRouterProvider).push<void>('/listings/listing-1'),
    );
    await tester.pumpAndSettle();
    final respond = find.text('This is mine');
    await tapVisible(tester, respond);
    bool response(SentRequest request) =>
        request.method == 'POST' &&
        request.path.endsWith('/lost-and-found/responses');
    expect(server.sent.where(response), isEmpty);
    expect(find.text('Check this value.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('lost-found-claim')),
      '  Blue label  ',
    );
    await tapVisible(tester, respond);
    expect(server.sent.singleWhere(response).json, {
      'description': 'Blue label',
    });
  });

  testWidgets('owner selects a claim and sees the remaining one in reserve', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final server = helpServer(
      listing: notice(),
      incoming: [
        {
          ...helpInteractionJson(id: 'first'),
          'claim_description': 'Blue label',
        },
        {
          ...helpInteractionJson(id: 'second'),
          'claim_description': 'Red label',
        },
      ],
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    unawaited(
      container.read(appRouterProvider).push<void>('/listings/listing-1'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Blue label'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('lost-found-select-first')));
    final sent = server.sent.singleWhere(
      (request) => request.path.endsWith('/interactions/first/transition'),
    );
    expect(sent.json['status'], 'accepted');
    expect(find.text('In reserve'), findsOneWidget);
    expect(find.text('Select owner'), findsNothing);
  });
}
