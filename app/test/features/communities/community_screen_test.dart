import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/communities/club_catalog.dart';
import 'package:campus/src/features/communities/community_screens.dart';
import 'package:campus/src/features/complaints/presentation/complaint_labels.dart';
import 'package:campus/src/features/notifications/presentation/notification_settings_labels.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

class _Viewer extends MyProfile {
  @override
  Future<UserOutput?> build() async =>
      UserOutput.fromJson({...userJson, ...filledProfileJson});
}

Dio _dio(FakeHttpAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
    ..httpClientAdapter = adapter;
  addTearDown(dio.close);
  return dio;
}

Widget _app(Dio dio, Widget screen) => ProviderScope(
  overrides: [
    campusApiProvider.overrideWithValue(CampusApi(dio)),
    myProfileProvider.overrideWith(_Viewer.new),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: screen,
  ),
);

Map<String, Object?> _club(String id, String name, {bool frozen = false}) => {
  'id': id,
  'name': name,
  'description': '',
  'frozen': frozen,
  'inactive': false,
  'last_published_at': null,
  'publication_count': 3,
  'cover': null,
};

void main() {
  test('community reports have a localized target label', () {
    expect(
      complaintTargetLabel(
        lookupAppLocalizations(const Locale('en')),
        ComplaintTargetType.publication,
      ),
      'Community post',
    );
  });

  test('page publication notifications open the page and have a category', () {
    expect(
      notificationRoute('page.published', {'page_id': 'club'}),
      '/community-pages/club',
    );
    expect(notificationRoute('page.published', {}), isNull);
    expect(
      notificationTypeLabel(
        lookupAppLocalizations(const Locale('en')),
        'page.published',
      ),
      'New posts from pages you follow',
    );
  });

  testWidgets('a frozen club stays readable and its subscription can change', (
    tester,
  ) async {
    var subscribed = false;
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/subscription')) {
          subscribed = options.method == 'PUT';
          return ResponseBody.fromString('', 204);
        }
        if (options.path.endsWith('/posts')) {
          return jsonBody(200, {
            'items': [
              {
                'id': 'post',
                'page_id': 'club',
                'page_name': 'Robotics',
                'body': 'Lab open tomorrow',
                'photos': <Object?>[],
                'status': 'published',
                'hide_source': null,
                'created_at': '2026-12-01T12:00:00Z',
                'edited_at': null,
                'pinned_until': null,
                'closed': false,
                'can_edit': false,
              },
            ],
          });
        }
        return jsonBody(200, {
          'id': 'club',
          'kind': 'club',
          'name': 'Robotics',
          'description': 'Build robots together',
          'area_id': null,
          'owner_id': null,
          'transfer_to_id': null,
          'frozen': true,
          'inactive': false,
          'can_publish': false,
          'can_temporarily_hide': false,
          'can_subscribe': true,
          'subscribed': subscribed,
          'subscriber_count': subscribed ? 1 : 0,
          'cover': null,
        });
      });
    await tester.pumpWidget(
      _app(_dio(adapter), const CommunityScreen(id: 'club')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Robotics'), findsWidgets);
    expect(find.text('Frozen'), findsOneWidget);
    expect(find.text('Lab open tomorrow'), findsOneWidget);
    expect(find.text('New post'), findsNothing);
    expect(find.text('0 subscribers'), findsOneWidget);
    await tester.tap(find.text('Subscribe'));
    await tester.pumpAndSettle();
    expect(find.text('1 subscriber'), findsOneWidget);
    await tester.tap(find.text('Subscribed'));
    await tester.pumpAndSettle();
    expect(find.text('0 subscribers'), findsOneWidget);
    final writes = adapter.sent.where(
      (request) => request.path.endsWith('/subscription'),
    );
    expect(writes.map((request) => request.method), ['PUT', 'DELETE']);
    expect(
      writes.map((request) => request.headers['Idempotency-Key']).toSet(),
      hasLength(2),
    );
    expect(
      writes.every((request) => request.headers.containsKey('Idempotency-Key')),
      isTrue,
    );
  });

  testWidgets('my subscriptions requests the next cursor and can go back', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..route((options) {
        final first = options.queryParameters['cursor'] == null;
        return jsonBody(200, {
          'items': [
            first
                ? {'id': 'club', 'name': 'Robotics'}
                : {'id': 'dorm', 'name': 'Dorm'},
          ],
          'next_page': first ? 'next' : null,
        });
      });
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [campusApiProvider.overrideWithValue(CampusApi(dio))],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MyPageSubscriptionsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('My subscriptions'), findsOneWidget);
    expect(find.text('Robotics'), findsOneWidget);
    await tester.tap(find.text('Next page'));
    await tester.pumpAndSettle();
    expect(adapter.sent.last.query['cursor'], 'next');
    expect(find.text('Dorm'), findsOneWidget);
    await tester.tap(find.text('Previous page'));
    await tester.pumpAndSettle();
    expect(find.text('Robotics'), findsOneWidget);
  });

  test(
    'catalog continuation uses the same filters and skips duplicate clubs',
    () async {
      final adapter = FakeHttpAdapter()
        ..reply(200, {
          'items': [_club('art', 'Art')],
          'next_page': 'art-cursor',
        })
        ..reply(200, {
          'items': [_club('art', 'Art'), _club('lab', 'Art Lab')],
          'next_page': null,
        });
      final container = ProviderContainer.test(
        overrides: [
          campusApiProvider.overrideWithValue(CampusApi(_dio(adapter))),
        ],
      );
      final provider = clubCatalogProvider((
        search: 'Art',
        order: ClubOrder.name2,
      ));
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      await container.read(provider.notifier).loadNext();
      expect(adapter.sent.last.query, {
        'q': 'Art',
        'order_by': 'name',
        'cursor': 'art-cursor',
      });
      final catalog = container.read(provider).requireValue;
      expect(catalog.items.map((club) => club.id), ['art', 'lab']);
      expect(catalog.nextPage, isNull);
    },
  );

  testWidgets('the catalog shows club status and searches the entered text', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'items': [_club('lab', 'Robotics Lab', frozen: true)],
        'next_page': null,
      })
      ..reply(200, {'items': <Object?>[], 'next_page': null});
    await tester.pumpWidget(_app(_dio(adapter), const ClubCatalogScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Robotics Lab'), findsOneWidget);
    expect(find.text('Frozen'), findsOneWidget);
    expect(find.text('3 publications'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Chess  ');
    await tester.pump(clubSearchDelay);
    await tester.pumpAndSettle();
    expect(adapter.sent.last.query['q'], 'Chess');
    expect(find.text('No clubs found.'), findsOneWidget);
  });

  testWidgets('similar names appear before submission and leave save enabled', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {'items': <Object?>[], 'next_page': null})
      ..reply(200, {
        'items': [
          {'id': 'lab', 'name': 'Robotics Lab', 'frozen': false},
        ],
      });
    await tester.pumpWidget(_app(_dio(adapter), const ClubCatalogScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create club'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first,
      'Robtics Lab',
    );
    await tester.pump();
    await tester.pump(clubSearchDelay);
    await tester.pumpAndSettle();
    expect(adapter.sent.last.path, '/api/v1/community-pages/clubs/suggestions');
    expect(adapter.sent.last.query, {'name': 'Robtics Lab'});
    expect(find.text('Clubs with similar names'), findsOneWidget);
    expect(find.text('Robotics Lab'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNotNull,
    );
  });
}
