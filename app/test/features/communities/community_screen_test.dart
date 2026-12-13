import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/communities/club_catalog.dart';
import 'package:campus/src/features/communities/community_screens.dart';
import 'package:campus/src/features/communities/page_polls.dart';
import 'package:campus/src/features/communities/subscription_feed_screen.dart';
import 'package:campus/src/features/complaints/presentation/complaint_form.dart';
import 'package:campus/src/features/complaints/presentation/complaint_labels.dart';
import 'package:campus/src/features/notifications/presentation/notification_settings_labels.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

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

const _pollPage = {
  'id': 'club',
  'kind': 'club',
  'name': 'Robotics',
  'description': '',
  'area_id': null,
  'owner_id': null,
  'transfer_to_id': null,
  'frozen': false,
  'inactive': false,
  'can_publish': true,
  'can_temporarily_hide': false,
  'can_subscribe': true,
  'subscribed': true,
  'subscriber_count': 1,
  'poll_min_options': 2,
  'poll_max_options': 10,
  'poll_option_max_length': 100,
  'cover': null,
};

Map<String, Object?> _pollPost({
  required List<String> voted,
  required bool anonymous,
}) => {
  'id': 'poll',
  'page_id': 'club',
  'page_name': 'Robotics',
  'body': 'Which day?',
  'photos': <Object?>[],
  'status': 'published',
  'hide_source': null,
  'created_at': '2026-12-01T12:00:00Z',
  'edited_at': null,
  'pinned_until': null,
  'closed': false,
  'can_edit': false,
  'poll': {
    'options': [
      {
        'id': 'monday',
        'label': 'Monday',
        'votes': voted.contains('monday') ? 1 : 0,
      },
      {
        'id': 'friday',
        'label': 'Friday',
        'votes': voted.contains('friday') ? 1 : 0,
      },
    ],
    'anonymous': anonymous,
    'multiple': false,
    'allow_changes': true,
    'ends_at': null,
    'expired': false,
    'total_votes': voted.isEmpty ? 0 : 1,
    'my_option_ids': voted,
    'can_vote': true,
  },
};

void main() {
  test('comment choices preserve the server policy', () {
    for (final value in ['everyone', 'subscribers', 'nobody']) {
      expect(
        CommentSettings(policy: CommentSettingsPolicy.fromJson(value)).toJson(),
        {'policy': value},
      );
    }
  });

  for (final owner in [true, false]) {
    testWidgets('personal page opens empty with owner=$owner', (tester) async {
      var policy = 'everyone';
      final adapter = FakeHttpAdapter()
        ..route((options) {
          if (options.method == 'PUT') {
            expect(options.headers['Idempotency-Key'], isNotEmpty);
            if (options.path.endsWith('/comments')) {
              policy = SentRequest(options).json['policy'] as String;
              return ResponseBody.fromString('', 204);
            }
            expect(options.path, endsWith('/personal/person'));
          }
          if (options.path.endsWith('/posts')) {
            return jsonBody(200, {'items': <Object?>[]});
          }
          return jsonBody(200, {
            ..._pollPage,
            'kind': 'personal',
            'name': 'Alex',
            'can_publish': owner,
            'comment_policy': policy,
          });
        });
      await tester.pumpWidget(
        _app(_dio(adapter), const PersonalPageEntry(ownerId: 'person')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('No posts yet'), findsOneWidget);
      expect(find.text('New post'), owner ? findsOneWidget : findsNothing);
      expect(
        find.text('Who can comment'),
        owner ? findsOneWidget : findsNothing,
      );
      if (owner) {
        await tester.tap(find.text('Everyone'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Subscribers').last);
        await tester.pumpAndSettle();
        expect(policy, 'subscribers');
      }
    });
  }

  test('single-option drafts replace and multiple-option drafts toggle', () {
    expect(selectPollOption({'a'}, 'b', multiple: false), {'b'});
    expect(selectPollOption({'a'}, 'b', multiple: true), {'a', 'b'});
    expect(selectPollOption({'a', 'b'}, 'a', multiple: true), {'b'});
  });

  testWidgets('public pages and editable clubs keep distinct keyset queries', (
    tester,
  ) async {
    const path = '/api/v1/community-pages';
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path != path) return problemBody(404, 'not_found');
        final prefix = options.queryParameters['editable_clubs'] == true
            ? 'editable'
            : 'public';
        final items = options.queryParameters.containsKey('after')
            ? [
                {..._pollPage, 'id': '$prefix-50', 'name': '$prefix page 50'},
              ]
            : [
                for (var index = 0; index < 50; index++)
                  {
                    ..._pollPage,
                    'id': '$prefix-$index',
                    'name': '$prefix page $index',
                  },
              ];
        return jsonBody(200, {'items': items});
      });

    await tester.pumpWidget(
      _app(
        _dio(adapter),
        Stack(
          children: [
            const CommunitiesScreen(),
            Consumer(
              builder: (_, ref, _) {
                final clubs = ref.watch(editableClubsProvider).asData?.value;
                return Text(clubs == null ? '' : clubs.last.name);
              },
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('public page 0'), findsOneWidget);
    expect(find.text('editable page 50'), findsOneWidget);
    final requests = adapter.sent.where((request) => request.path == path);
    expect(
      requests
          .where((request) => !request.query.containsKey('editable_clubs'))
          .map((request) => request.query),
      [
        {'limit': 50},
        {'limit': 50, 'after': 'public-49'},
      ],
    );
    expect(
      requests
          .where((request) => request.query.containsKey('editable_clubs'))
          .map((request) => request.query),
      [
        {'limit': 50, 'editable_clubs': true},
        {'limit': 50, 'editable_clubs': true, 'after': 'editable-49'},
      ],
    );
  });

  for (final (screen, action, field, fieldKey, endpoint) in [
    (
      const ClubCatalogScreen(),
      'Create club',
      'Name',
      'name',
      '/api/v1/community-pages/clubs',
    ),
    (
      const CommunityScreen(id: 'club'),
      'New post',
      'Post text',
      'body',
      '/api/v1/community-pages/club/posts',
    ),
  ]) {
    testWidgets('$action retains input and keeps idempotency across retries', (
      tester,
    ) async {
      final adapter = FakeHttpAdapter()
        ..route((options) {
          if (options.method == 'POST' && options.path == endpoint) {
            return problemBody(403, 'forbidden');
          }
          if (options.path == '/api/v1/community-pages/club') {
            return jsonBody(200, _pollPage);
          }
          return jsonBody(200, {'items': <Object?>[], 'next_page': null});
        });
      await tester.pumpWidget(_app(_dio(adapter), screen));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      final input = find.widgetWithText(TextField, field);
      final save = find.widgetWithText(FilledButton, 'Save');
      final failure = tester.element(dialog).l10n.errorForbidden;
      await tester.enterText(input, 'Initial text');
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(failure), findsOneWidget);
        expect(find.text('Initial text'), findsOneWidget);
      }
      await tester.enterText(input, 'Changed text');
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      final attempts = adapter.sent
          .where(
            (request) => request.method == 'POST' && request.path == endpoint,
          )
          .toList();
      expect(attempts.map((request) => request.json[fieldKey]), [
        'Initial text',
        'Initial text',
        'Changed text',
      ]);
      final keys = attempts
          .map((request) => request.headers['Idempotency-Key'])
          .toList();
      expect(keys, everyElement(isA<String>()));
      expect(keys[1], keys[0]);
      expect(keys[2], isNot(keys[0]));
    });
  }

  testWidgets('create an anonymous poll from a community page', (tester) async {
    var published = false;
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/posts')) {
          if (options.method == 'POST') {
            published = true;
            return jsonBody(201, _pollPost(voted: [], anonymous: true));
          }
          return jsonBody(200, {
            'items': [if (published) _pollPost(voted: [], anonymous: true)],
          });
        }
        return jsonBody(200, _pollPage);
      });
    await tester.pumpWidget(
      _app(_dio(adapter), const CommunityScreen(id: 'club')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New poll'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Question'),
      'Which day?',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Option 1'),
      'Monday',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Option 2'),
      'Friday',
    );
    await tester.ensureVisible(find.text('Anonymous poll'));
    await tester.tap(find.text('Anonymous poll'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final request = adapter.sent.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(request.headers['Idempotency-Key'], isNotNull);
    expect(request.json['body'], 'Which day?');
    expect(request.json['poll'], containsPair('anonymous', true));
    expect(request.json['poll'], containsPair('options', ['Monday', 'Friday']));
    expect(find.text('Which day?'), findsOneWidget);
    expect(find.byTooltip('Voters for Monday'), findsNothing);
  });

  testWidgets('vote, see results, change the vote and open the voter list', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var voted = <String>[];
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/vote')) {
          voted = (SentRequest(options).json['option_ids']! as List)
              .cast<String>();
          return ResponseBody.fromString('', 204);
        }
        if (options.path.endsWith('/voters')) {
          return jsonBody(200, {
            'items': [
              {'id': 'voter', 'first_name': 'Sam', 'last_name': 'Lee'},
            ],
            'next_page': null,
          });
        }
        if (options.path.endsWith('/posts')) {
          return jsonBody(200, {
            'items': [_pollPost(voted: voted, anonymous: false)],
          });
        }
        return jsonBody(200, _pollPage);
      });
    await tester.pumpWidget(
      _app(_dio(adapter), const CommunityScreen(id: 'club')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Monday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vote'));
    await tester.pumpAndSettle();
    expect(find.text('You voted'), findsOneWidget);
    expect(find.text('Your choice · Votes: 1'), findsOneWidget);
    expect(find.text('Total voters: 1'), findsOneWidget);
    await tester.tap(find.text('Friday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change vote'));
    await tester.pumpAndSettle();
    expect(voted, ['friday']);
    final writes = adapter.sent.where((request) => request.method == 'PUT');
    expect(writes, hasLength(2));
    expect(
      writes.map((request) => request.headers['Idempotency-Key']).toSet(),
      hasLength(2),
    );
    await tester.tap(find.byTooltip('Voters for Friday'));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsOneWidget);
  });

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

  void publicationActions(
    String description, {
    String status = 'published',
    bool editable = true,
    List<String> voted = const [],
    bool pollBounds = true,
    bool moderator = false,
    required Set<String> shown,
  }) {
    testWidgets('publication actions: $description', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final adapter = FakeHttpAdapter()
        ..route((options) {
          if (options.path.endsWith('/posts')) {
            return jsonBody(200, {
              'items': [
                {
                  ..._pollPost(voted: voted, anonymous: true),
                  'status': status,
                  'can_edit': editable,
                  if (status == 'hidden') 'poll': null,
                },
              ],
            });
          }
          return jsonBody(200, {
            ..._pollPage,
            'can_temporarily_hide': moderator,
            if (!pollBounds) 'poll_max_options': null,
          });
        });
      await tester.pumpWidget(
        _app(_dio(adapter), const CommunityScreen(id: 'club')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Which day?'), findsOneWidget);
      for (final tooltip in ['Edit post', 'Delete', 'Temporarily hide']) {
        expect(
          find.byTooltip(tooltip),
          shown.contains(tooltip) ? findsOneWidget : findsNothing,
        );
      }
      expect(
        find.byType(ReportContentButton),
        status == 'published' ? findsOneWidget : findsNothing,
      );
    });
  }

  publicationActions(
    'editable poll with no votes',
    shown: {'Edit post', 'Delete'},
  );
  publicationActions(
    'poll after voting',
    voted: ['monday'],
    moderator: true,
    shown: {'Delete', 'Temporarily hide'},
  );
  publicationActions(
    'poll without configured bounds',
    pollBounds: false,
    moderator: true,
    shown: {'Delete', 'Temporarily hide'},
  );
  publicationActions(
    'hidden post',
    status: 'hidden',
    moderator: true,
    shown: {'Delete'},
  );
  publicationActions(
    'moderator without edit access',
    editable: false,
    moderator: true,
    shown: {'Temporarily hide'},
  );

  testWidgets(
    'publication delete cancels without a write and retries with the same key',
    (tester) async {
      const postPath = '/api/v1/community-pages/club/posts/poll';
      var attempts = 0;
      final adapter = FakeHttpAdapter()
        ..route((options) {
          if (options.path == postPath && options.method == 'DELETE') {
            attempts++;
            return attempts == 1
                ? problemBody(500, 'internal_error')
                : ResponseBody.fromString('', 204);
          }
          if (options.path.endsWith('/posts')) {
            return jsonBody(200, {
              'items': [
                if (attempts < 2)
                  {
                    ..._pollPost(voted: [], anonymous: true),
                    'can_edit': true,
                    'poll': null,
                  },
              ],
            });
          }
          return jsonBody(200, _pollPage);
        });
      await tester.pumpWidget(
        _app(_dio(adapter), const CommunityScreen(id: 'club')),
      );
      await tester.pumpAndSettle();
      Future<void> openConfirmation() async {
        final button = find.byTooltip('Delete');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('Delete this post?'), findsOneWidget);
      }

      await openConfirmation();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(attempts, 0);

      for (var attempt = 1; attempt <= 2; attempt++) {
        await openConfirmation();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(attempts, attempt);
      }
      final deletes = adapter.sent.where(
        (request) => request.method == 'DELETE',
      );
      expect(deletes.map((request) => request.path), [postPath, postPath]);
      final keys = deletes.map((request) => request.headers['Idempotency-Key']);
      expect(keys.first, isNotNull);
      expect(keys.last, keys.first);
      expect(find.text('Which day?'), findsNothing);
    },
  );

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

  testWidgets('opens the exact post comments and sends only on explicit tap', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const base = '/api/v1/community-pages/club';
    const thread = '$base/posts/poll/comments';
    const comment = {
      'id': 'saved',
      'created_at': '2026-12-13T13:00:00Z',
      'author_id': 'synthetic-reader',
      'author_name': 'Reader',
      'body': 'Synthetic exact comment',
      'parent_id': null,
      'quote': null,
      'status': 'published',
      'hide_source': null,
      'edited_at': null,
      'can_edit': true,
      'can_delete': true,
      'can_hide': false,
    };
    final adapter = FakeHttpAdapter()
      ..route((options) {
        return switch ((options.path, options.method)) {
          ('/api/v1/auth/token/refresh', _) => jsonBody(200, tokensJson(1)),
          (base, 'GET') => jsonBody(200, _pollPage),
          ('$base/posts', 'GET') => jsonBody(200, {
            'items': [
              {..._pollPost(voted: [], anonymous: true), 'poll': null},
            ],
          }),
          (thread, 'GET') => jsonBody(200, {
            'items': <Object?>[],
            'can_comment': true,
            'next_offset': null,
          }),
          (thread, 'POST') => jsonBody(201, comment),
          _ => jsonBody(200, {'items': <Object?>[], 'next_page': null}),
        };
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    container.read(appRouterProvider).go(AppRoutes.communityPageOf('club'));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('page-comments:poll'));
    await tester.ensureVisible(open);
    expect(adapter.sent.where((request) => request.path == thread), isEmpty);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('No comments yet.'), findsOneWidget);
    final draft = find.byKey(const Key('page-comment-draft'));
    await tester.enterText(draft, 'Synthetic exact comment');
    await tester.pumpAndSettle();
    expect(adapter.sent.where((r) => r.path == thread).map((r) => r.method), [
      'GET',
    ]);
    await tester.tap(find.byKey(const Key('page-comment-send')));
    await tester.pumpAndSettle();
    expect(find.text('Comment posted.'), findsOneWidget);
    expect(find.text('Synthetic exact comment'), findsOneWidget);
    final calls = adapter.sent.where((r) => r.path == thread).toList();
    expect(calls.map((r) => r.method), ['GET', 'POST']);
    expect(calls.first.query['limit'], 20);
    expect(calls.last.json['body'], 'Synthetic exact comment');
    expect(calls.last.headers['Idempotency-Key'], isNotEmpty);
    expect(calls.last.headers['Authorization'], isNotEmpty);
  });

  testWidgets('comments open scoped edit, owner hide, and own delete', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const base = '/api/v1/community-pages/club';
    const thread = '$base/posts/poll/comments';
    const ownPath = '$thread/own';
    const hidePath = '$thread/other/hide';
    const fields = {
      'created_at': '2026-12-13T13:00:00Z',
      'parent_id': null,
      'quote': null,
      'status': 'published',
      'hide_source': null,
      'edited_at': null,
      'can_hide': true,
    };
    var ownBody = 'My original comment';
    var deleted = false;
    var hidden = false;
    Map<String, Object?> own() => {
      ...fields,
      'id': 'own',
      'author_id': 'synthetic-reader',
      'author_name': 'Reader',
      'body': ownBody,
      'can_edit': true,
      'can_delete': true,
    };
    const other = {
      ...fields,
      'id': 'other',
      'author_id': 'synthetic-other',
      'author_name': 'Another reader',
      'body': 'Comment to hide',
      'can_edit': false,
      'can_delete': false,
    };
    final adapter = FakeHttpAdapter()
      ..route((options) {
        return switch ((options.path, options.method)) {
          ('/api/v1/auth/token/refresh', _) => jsonBody(200, tokensJson(1)),
          (base, 'GET') => jsonBody(200, {
            ..._pollPage,
            'kind': 'personal',
            'owner_id': 'synthetic-reader',
            'comment_policy': 'everyone',
          }),
          ('$base/posts', 'GET') => jsonBody(200, {
            'items': [
              {..._pollPost(voted: [], anonymous: true), 'poll': null},
            ],
          }),
          (thread, 'GET') => jsonBody(200, {
            'items': [if (!deleted) own(), if (!hidden) other],
            'can_comment': true,
            'next_offset': null,
          }),
          (ownPath, 'PUT') => (() {
            ownBody = SentRequest(options).json['body'] as String;
            return jsonBody(200, own());
          })(),
          (hidePath, 'PUT') => (() {
            hidden = true;
            return ResponseBody.fromString('', 204);
          })(),
          (ownPath, 'DELETE') => (() {
            deleted = true;
            return ResponseBody.fromString('', 204);
          })(),
          _ => jsonBody(200, {'items': <Object?>[], 'next_page': null}),
        };
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    container.read(appRouterProvider).go(AppRoutes.communityPageOf('club'));
    await tester.pumpAndSettle();
    final open = find.byKey(const ValueKey('page-comments:poll'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('page-comment-delete-other')), findsNothing);

    final confirm = find.byKey(const Key('page-comment-manage-confirm'));
    final cancel = find.byKey(const Key('page-comment-manage-cancel'));
    await tester.tap(find.byKey(const Key('page-comment-edit-own')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('page-comment-manage-body')),
      'My revised comment',
    );
    await tester.pumpAndSettle();
    expect(ownBody, 'My original comment');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('My revised comment'), findsOneWidget);

    final hide = find.byKey(const Key('page-comment-hide-other'));
    await tester.tap(hide);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Hide this comment from other readers?'),
      findsOneWidget,
    );
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(hidden, isFalse);
    await tester.tap(hide);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('Comment to hide'), findsNothing);

    await tester.tap(find.byKey(const Key('page-comment-delete-own')));
    await tester.pumpAndSettle();
    expect(deleted, isFalse);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('No comments yet.'), findsOneWidget);

    final mutations = adapter.sent.where(
      (r) => r.path == ownPath || r.path == hidePath,
    );
    expect(mutations.map((r) => (r.method, r.path)), [
      ('PUT', ownPath),
      ('PUT', hidePath),
      ('DELETE', ownPath),
    ]);
    expect(
      mutations.map((r) => r.headers['Idempotency-Key']).toSet(),
      hasLength(3),
    );
    expect(mutations.every((r) => r.headers['Authorization'] != null), isTrue);
    expect(
      adapter.sent.where((r) => r.path == thread && r.method == 'GET'),
      hasLength(4),
    );
  });

  testWidgets(
    'post reactions read once on open and only set or remove on taps',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const base = '/api/v1/community-pages/club';
      const read = '$base/posts/poll/reactions';
      const write = '$base/posts/poll/reaction';
      String? selected;
      var failRefresh = false;
      final adapter = FakeHttpAdapter()
        ..route((options) {
          return switch ((options.path, options.method)) {
            ('/api/v1/auth/token/refresh', _) => jsonBody(200, tokensJson(1)),
            (base, 'GET') => jsonBody(200, _pollPage),
            ('$base/posts', 'GET') => jsonBody(200, {
              'items': [
                {..._pollPost(voted: [], anonymous: true), 'poll': null},
              ],
            }),
            (read, 'GET') when failRefresh => (() {
              failRefresh = false;
              return problemBody(503, 'internal_error');
            })(),
            (read, 'GET') => jsonBody(200, {
              'counts': [
                if (selected != null) {'kind': selected, 'count': 1},
              ],
              'own_kind': selected,
              'can_react': true,
            }),
            (write, 'PUT') => (() {
              selected = SentRequest(options).json['kind'] as String;
              failRefresh = true;
              return ResponseBody.fromString('', 204);
            })(),
            (write, 'DELETE') => (() {
              selected = null;
              return ResponseBody.fromString('', 204);
            })(),
            _ => jsonBody(200, {'items': <Object?>[], 'next_page': null}),
          };
        });
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(
          const AppSettings(language: AppLanguage.english),
        ),
        adapter: adapter,
      );
      container.read(appRouterProvider).go(AppRoutes.communityPageOf('club'));
      await tester.pumpAndSettle();
      expect(
        adapter.sent.where((r) => r.path == read || r.path == write),
        isEmpty,
      );
      final open = find.byKey(const ValueKey('page-reactions:poll'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(adapter.sent.where((r) => r.path == read), hasLength(1));
      const actionKey = Key('publication-reaction-action-like');
      await tester.tap(find.byKey(actionKey));
      await tester.pumpAndSettle();
      expect(selected, 'like');
      expect(find.textContaining('Reaction saved'), findsOneWidget);
      expect(
        find.byKey(const Key('publication-reaction-retry-write')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('publication-reaction-read')));
      await tester.pumpAndSettle();
      expect(adapter.sent.where((r) => r.path == write), hasLength(1));
      await tester.tap(find.byKey(actionKey));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      final writes = adapter.sent.where((r) => r.path == write).toList();
      expect(writes.map((r) => r.method), ['PUT', 'DELETE']);
      expect(
        writes.map((r) => r.headers['Idempotency-Key']).toSet(),
        hasLength(2),
      );
      expect(writes.every((r) => r.headers['Authorization'] != null), isTrue);
      expect(adapter.sent.where((r) => r.path == read), hasLength(4));
    },
  );

  testWidgets('subscription feed opens by choice and rechecks an exact card', (
    tester,
  ) async {
    const id = '24000000-1000-4000-8000-000000000001';
    const page = '24000000-1000-4000-8000-000000000002';
    const path = '/api/v1/subscription-feed';
    const card = {
      'id': id,
      'page_id': page,
      'kind': 'poll',
      'title': 'Robotics',
      'excerpt': 'Synthetic weekly question',
      'created_at': '2026-12-13T13:00:00Z',
    };
    final adapter = FakeHttpAdapter()
      ..route((options) {
        return switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          '/api/v1/community-pages/subscriptions' => jsonBody(200, {
            'items': [
              {'id': page, 'name': 'Robotics subscription'},
            ],
            'next_page': null,
          }),
          path => jsonBody(200, {
            'items': [card],
            'next_page': null,
          }),
          '$path/poll/$id' => jsonBody(404, {
            'type': 'about:blank',
            'status': 404,
            'title': 'Not found',
          }),
          _ => jsonBody(200, {'items': <Object?>[], 'next_page': null}),
        };
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    final router = container.read(appRouterProvider);
    router.go(AppRoutes.pageSubscriptions);
    await tester.pumpAndSettle();
    expect(find.text('My subscriptions'), findsOneWidget);
    expect(adapter.sent.where((request) => request.path == path), isEmpty);
    await tester.tap(find.byTooltip('Subscription feed'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic weekly question'), findsOneWidget);
    expect(
      adapter.sent
          .where((request) => request.path == path)
          .single
          .query['size'],
      20,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Open page'));
    await tester.pumpAndSettle();
    expect(
      adapter.sent.where((request) => request.path == '$path/poll/$id'),
      hasLength(1),
    );
    expect(find.text('Synthetic weekly question'), findsNothing);
    expect(find.byType(SubscriptionFeedScreen), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, 320));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic weekly question'), findsOneWidget);
    expect(
      container.read(authStatusProvider).value,
      AuthenticationStatus.authenticated,
    );
    final callsBeforeSwitch = adapter.sent.length;
    unawaited(
      container
          .read(authStorageProvider)
          .write(
            const AuthToken(
              accessToken: 'synthetic-other',
              refreshToken: 'synthetic-other-refresh',
            ),
          ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Synthetic weekly question'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Refresh feed'), findsOneWidget);
    expect(adapter.sent.length, callsBeforeSwitch);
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
