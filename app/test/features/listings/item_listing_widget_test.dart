import 'dart:async';

import 'package:campus/src/core/api/generated/campus_api.dart'
    show AssistantContextKind;
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/assistant/presentation/assistant_context.dart';
import 'package:campus/src/features/complaints/presentation/complaint_form.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/presentation/listing_share_button.dart';
import 'package:campus/src/features/listings/presentation/my_screens.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'photo_fixtures.dart';
import 'reservation_widget_test.dart' show participationJson;

const _listingPath = '/api/v1/listings/listing-1';
const _reserve = Key('item-reserve');
const _propose = Key('item-propose-exchange');

class _ControlledNetwork extends NetworkStatus {
  // A fixture response cannot override a simulated device disconnection.
  @override
  void reachable() {}
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeHttpAdapter server, {
  AppSettings settings = const AppSettings(language: AppLanguage.english),
  String listingId = 'listing-1',
}) async {
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(settings),
    adapter: server,
    overrides: [networkStatusProvider.overrideWith(_ControlledNetwork.new)],
  );
  unawaited(
    container.read(appRouterProvider).push<void>('/listings/$listingId'),
  );
  await tester.pumpAndSettle();
  return container;
}

Map<String, Object?> _listing({
  String id = 'listing-1',
  String kind = 'giveaway',
  String author = 'other',
  String status = 'active',
}) =>
    listingJson(id: id, kind: kind, author: author, status: status)
      ..['expires_at'] = '2099-01-01T00:00:00Z';

void _compact(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

void main() {
  testWidgets('Russian visitor can browse photos at 200% with a sticky CTA', (
    tester,
  ) async {
    _compact(tester);
    const listingId = '5a63edd9-87c1-4435-9082-b543a56e0af8';
    final server =
        FakeHttpAdapter(
          photos: {
            'items': [photoJson('first'), photoJson('second')],
          },
        )..route(
          (r) => switch (r.path) {
            '/api/v1/listings/$listingId' => jsonBody(
              200,
              _listing(id: listingId)
                ..['title'] = 'Настольная лампа с регулируемым плафоном'
                ..['description'] = 'Работает отлично. Забрать можно вечером.'
                ..['trust_min_completed'] = 2,
            ),
            '/api/v1/listings/reservations/mine' => jsonBody(200, pageJson([])),
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            _ => problemBody(404, 'not_found'),
          },
        );
    await _open(
      tester,
      server,
      settings: const AppSettings(language: AppLanguage.russian),
      listingId: listingId,
    );
    final actions = tester.widget<AppBar>(find.byType(AppBar)).actions!;
    expect(actions, [
      isA<ListingShareButton>(),
      isA<AssistantContextButton>()
          .having(
            (button) => button.target.kind,
            'kind',
            AssistantContextKind.listing,
          )
          .having((button) => button.target.id, 'listing id', listingId)
          .having((button) => button.iconOnly, 'icon only', true),
      isA<FavoriteButton>().having(
        (button) => button.bookmark,
        'bookmark',
        true,
      ),
      isA<ReportContentButton>().having(
        (button) => button.subject,
        'subject',
        'Настольная лампа с регулируемым плафоном',
      ),
    ]);
    expect(find.byTooltip('Спросить ассистента').hitTestable(), findsOneWidget);
    expect(find.text('Вещь'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    final gallery = find.byKey(const Key('listing-gallery'));
    await tester.drag(gallery, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.tap(gallery);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    Navigator.of(tester.element(find.byType(InteractiveViewer))).pop();
    await tester.pumpAndSettle();
    final reserve = find.byKey(_reserve);
    expect(reserve.hitTestable(), findsOneWidget);
    expect(find.text('Забронировать'), findsOneWidget);
    expect(find.text('Задать вопрос'), findsOneWidget);
    await tester.drag(gallery, const Offset(0, -420));
    await tester.pumpAndSettle();
    expect(reserve.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reservation refreshes into your own pending request', (
    tester,
  ) async {
    var reserved = false;
    final server = FakeHttpAdapter()
      ..route(
        (r) => switch (r.path) {
          _listingPath => jsonBody(
            200,
            _listing(status: reserved ? 'busy' : 'active'),
          ),
          '/api/v1/listings/reservations/mine' => jsonBody(
            200,
            pageJson([if (reserved) participationJson(status: 'pending')]),
          ),
          '$_listingPath/reservations' => () {
            reserved = true;
            return jsonBody(201, participationJson(status: 'pending'));
          }(),
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          _ => problemBody(404, 'not_found'),
        },
      );
    await _open(tester, server);
    await tester.tap(find.byKey(_reserve));
    await tester.pumpAndSettle();

    expect(find.byKey(_reserve), findsNothing);
    expect(find.text('Join queue'), findsNothing);
    expect(find.text('Ask a question'), findsOneWidget);
    await tester.tap(find.text('My arrangement'));
    await tester.pumpAndSettle();
    expect(find.text('Pending').hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('timeline-open-interaction-1')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('archived loan keeps handover and return distinct at 200%', (
    tester,
  ) async {
    _compact(tester);
    var stage = <String, Object?>{};
    final server = FakeHttpAdapter()
      ..route(
        (r) => switch (r.path) {
          _listingPath => jsonBody(
            200,
            _listing(kind: 'loan', status: 'expired')
              ..['loan_days'] = 2
              ..['archived_at'] = '2026-11-18T12:00:00Z',
          ),
          '/api/v1/listings/reservations/mine' => jsonBody(
            200,
            pageJson([
              {...participationJson(kind: 'loan'), ...stage},
            ]),
          ),
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          _ => problemBody(404, 'not_found'),
        },
      );
    final container = await _open(
      tester,
      server,
      settings: const AppSettings(
        language: AppLanguage.english,
        themeMode: ThemeMode.dark,
      ),
    );

    expect(find.byKey(_reserve), findsNothing);
    expect(find.text('Join queue'), findsNothing);
    await tester.tap(find.text('My arrangement'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('loan-scan-handover')), findsOneWidget);
    expect(find.byKey(const Key('loan-show-return')), findsNothing);

    stage = {
      'stage': 'issued',
      'return_due_at': '2026-11-19T12:00:00Z',
      'overdue': true,
    };
    container.invalidate(listingParticipationProvider('listing-1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('loan-scan-handover')), findsNothing);
    expect(find.byKey(const Key('loan-show-return')), findsOneWidget);
    expect(
      find.byKey(const Key('loan-return-due-interaction-1')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    container.read(networkStatusProvider.notifier).unreachable();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('loan-show-return')), findsOneWidget);
    expect(find.text('Ask a question'), findsNothing);
  });

  testWidgets('an alumni viewer has no exchange or new chat action', (
    tester,
  ) async {
    final server =
        FakeHttpAdapter(
          me: {
            ...userJson,
            ...filledProfileJson,
            'account_type': 'former_employee',
          },
        )..route(
          (r) => switch (r.path) {
            _listingPath => jsonBody(
              200,
              _listing(kind: 'exchange')..['audience'] = 'community',
            ),
            '$_listingPath/exchange-offers' => jsonBody(200, pageJson([])),
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            _ => problemBody(404, 'not_found'),
          },
        );
    await _open(tester, server);
    expect(find.text('Exchange'), findsOneWidget);
    expect(find.byKey(_propose), findsNothing);
    expect(find.text('Ask a question'), findsNothing);
  });

  testWidgets(
    'permission loss removes the previously loaded listing and photos',
    (tester) async {
      var blocked = false;
      final server =
          FakeHttpAdapter(
            photos: {
              'items': [photoJson('first')],
            },
          )..route(
            (r) => switch (r.path) {
              _listingPath =>
                blocked
                    ? problemBody(404, 'not_found')
                    : jsonBody(200, _listing()),
              '/api/v1/listings/reservations/mine' => jsonBody(
                200,
                pageJson([]),
              ),
              '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
              _ => problemBody(404, 'not_found'),
            },
          );
      final container = await _open(tester, server);
      expect(find.byKey(const Key('listing-gallery')), findsOneWidget);
      expect(find.byKey(_reserve), findsOneWidget);

      container.read(networkStatusProvider.notifier).unreachable();
      await tester.pumpAndSettle();
      expect(find.byKey(_reserve), findsNothing);
      expect(find.text('A desk'), findsOneWidget);

      await tester.tap(find.byKey(const Key('listing-gallery')));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);

      blocked = true;
      container.invalidate(listingProvider('listing-1'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(
        find.byKey(const Key('listing-gallery'), skipOffstage: false),
        findsNothing,
      );
      expect(find.byKey(_reserve, skipOffstage: false), findsNothing);
      expect(find.text('A desk', skipOffstage: false), findsNothing);
    },
  );

  testWidgets('claiming a queue offer applies the server trust decision', (
    tester,
  ) async {
    final entry = waitlistJson(
      status: 'offered',
      position: 1,
      expires: clock.now().add(const Duration(hours: 1)),
    );
    final server = FakeHttpAdapter()
      ..route(
        (r) => switch (r.path) {
          _listingPath => jsonBody(
            200,
            _listing()..['trust_min_completed'] = 3,
          ),
          '$_listingPath/waitlist/me' => jsonBody(200, entry),
          '$_listingPath/waitlist/offer/accept' => problemBody(
            409,
            'trust_threshold',
          ),
          '/api/v1/listings/reservations/mine' => jsonBody(200, pageJson([])),
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          _ => problemBody(404, 'not_found'),
        },
      );
    await _open(tester, server);
    expect(find.byKey(_reserve), findsNothing);
    await tester.tap(find.text('Place offer'));
    await tester.pumpAndSettle();
    final confirm = find.byKey(const Key('offer-accept-listing-1'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(
      find.text('You do not meet this listing’s trust requirements.'),
      findsOneWidget,
    );
    expect(confirm, findsNothing);
    expect(find.byKey(const Key('offer-decline-listing-1')), findsOneWidget);
    expect(find.text('My arrangement'), findsNothing);
    expect(
      server.sent
          .singleWhere((r) => r.path.endsWith('/waitlist/offer/accept'))
          .headers['Idempotency-Key'],
      isNotEmpty,
    );
  });
}
