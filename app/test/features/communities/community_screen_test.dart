import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/notification_route.dart';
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
          'can_publish': false,
          'can_temporarily_hide': false,
          'can_subscribe': true,
          'subscribed': subscribed,
          'subscriber_count': subscribed ? 1 : 0,
          'cover': null,
        });
      });
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          campusApiProvider.overrideWithValue(CampusApi(dio)),
          myProfileProvider.overrideWith(_Viewer.new),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CommunityScreen(id: 'club'),
        ),
      ),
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
}
