import 'dart:async';
import 'dart:io';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/api_client.dart' show AffiliationState;
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../public_profile/public_profile_fixtures.dart';
import 'profile_fixtures.dart';
import 'reputation_fixture.dart';

const _portraitUrl = 'https://campus.test/portrait.jpg';

void main() {
  late Uint8List portrait;
  late Uint8List publicPortrait;

  setUpAll(() async {
    final loader = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      loader.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await loader.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    portrait = File('test/features/profile/fixtures/profile_portrait.jpg')
        .readAsBytesSync();
    publicPortrait = File('test/features/profile/fixtures/public_portrait.jpg')
        .readAsBytesSync();
  });

  final publicLocation = AppRoutes.userProfileOf(otherUserId);
  for (final (name, route, width, scale, mode) in [
    ('own', AppRoutes.profile, 390.0, 1.0, ThemeMode.light),
    ('own_links', AppRoutes.profile, 390.0, 1.0, ThemeMode.light),
    ('own_reputation', AppRoutes.profile, 390.0, 1.0, ThemeMode.light),
    ('own_empty', AppRoutes.profile, 390.0, 1.0, ThemeMode.light),
    ('public', publicLocation, 390.0, 1.0, ThemeMode.light),
    ('public_reviews', publicLocation, 390.0, 1.0, ThemeMode.light),
    ('restricted', publicLocation, 390.0, 1.0, ThemeMode.light),
    ('private_large', publicLocation, 320.0, 2.0, ThemeMode.light),
    ('editor_dark', AppRoutes.profileEdit, 390.0, 1.0, ThemeMode.dark),
    ('editor_dirty_dark', AppRoutes.profileEdit, 390.0, 1.0, ThemeMode.dark),
    ('editor_large', AppRoutes.profileEdit, 320.0, 2.0, ThemeMode.dark),
    ('skills', AppRoutes.profileSkills, 390.0, 1.0, ThemeMode.light),
  ]) {
    testWidgets('$name profile composition', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final adapter = _server(empty: name == 'own_empty');
      final memory = MemoryImage(portrait);
      final publicMemory = MemoryImage(publicPortrait);
      final api = FakePublicProfileApi()
        ..profile = switch (name) {
          'restricted' => graduateProfile(),
          'private_large' => const PublicProfile(
            id: otherUserId,
            firstName: 'Александра',
            lastName: 'Константинопольская',
            accountKind: AccountKind.employee,
            limited: false,
            ratingCount: 0,
            detailsHidden: true,
          ),
          _ => const PublicProfile(
            id: otherUserId,
            firstName: 'Анна',
            lastName: 'Морозова',
            accountKind: AccountKind.student,
            limited: false,
            rating: 4.62,
            ratingCount: 7,
            photoUrl: _portraitUrl,
            canSkills: ['Копирайтинг', 'Организация событий', 'Презентации'],
            wantsSkills: ['Проектирование интерфейсов'],
            counters: ProfileCounters(
              completedInteractions: 12,
              noShows: 1,
              cancelledAfterAcceptance: 2,
              lateCancellations: 3,
            ),
            tags: [(code: 'punctual', count: 5)],
            details: ProfileDetails(
              city: 'Москва',
              faculty: 'Факультет экономики',
              dormitory: 'Общежитие № 3',
              course: 2,
              facultyAffiliation: AffiliationState.confirmed,
              dormitoryAffiliation: AffiliationState.expired,
            ),
          ),
        };
      // Seed the public photo in Flutter's image cache before navigation.
      final images = PaintingBinding.instance.imageCache;
      const network = NetworkImage(_portraitUrl);
      images.putIfAbsent(
        network,
        () => publicMemory.resolve(ImageConfiguration.empty).completer!,
      );
      addTearDown(() => images.evict(network));

      final settings = InMemorySettingsRepository(
        AppSettings(language: AppLanguage.russian, themeMode: mode),
      );
      final container = ProviderContainer(
        overrides: [
          ...apiOverrides(
            adapter: adapter,
            settings: settings,
            secure: signedInStorage,
            photoImageFactory: (_, {required cacheKey}) => memory,
          ),
          publicProfileApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      await container.read(authStatusProvider.future);
      const frame = Key('profile-golden');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const RepaintBoundary(key: frame, child: CampusApp()),
        ),
      );
      container.read(appRouterProvider).go(route);
      await tester.runAsync(() async {
        for (final image in [memory, publicMemory]) {
          await image
              .resolve(ImageConfiguration.empty)
              .completer!
              .addListenerFuture();
        }
      });
      await tester.pumpAndSettle();

      final anchor = switch (name) {
        'own_links' => const Key('profile-reviews'),
        'own_reputation' => const Key('profile-reputation'),
        'public_reviews' => const Key('public-profile-reviews'),
        _ => null,
      };
      if (anchor != null) {
        await tester.scrollUntilVisible(
          find.byKey(anchor),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }
      if (name == 'editor_dirty_dark') {
        final course = find.byKey(const Key('profile-course'));
        await tester.ensureVisible(course);
        await tester.tap(course);
        await tester.pumpAndSettle();
        await tester.tap(find.text('3 курс').last);
        await tester.pumpAndSettle();
        expect(find.text('Данные кампуса не сохранены'), findsOneWidget);
      }
      if (name == 'editor_large') {
        final faculty = find.byKey(const Key('profile-faculty-city-moscow'));
        await tester.ensureVisible(faculty);
        await tester.pumpAndSettle();
        await tester.tap(faculty);
        await tester.pumpAndSettle();
        expect(find.text('Факультет экономики').hitTestable(), findsOneWidget);
        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();
        final save = find.byKey(const Key('profile-save'));
        await tester.ensureVisible(save);
        await tester.pumpAndSettle();
        expect(save.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(frame),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}

extension on ImageStreamCompleter {
  Future<void> addListenerFuture() {
    final ready = Completer<void>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (image, _) {
        image.dispose();
        ready.complete();
        removeListener(listener);
      },
      onError: (error, stack) {
        ready.completeError(error, stack);
        removeListener(listener);
      },
    );
    addListener(listener);
    return ready.future;
  }
}

FakeHttpAdapter _server({required bool empty}) {
  final server = FakeHttpAdapter(
    me: {
      ...userJson,
      ...filledProfileJson,
      'first_name': 'Александр',
      'last_name': 'Соколов',
      'faculty_affiliation': 'confirmed',
      'dormitory_affiliation': 'expired',
    },
    photo: empty ? null : photoJson('portrait'),
    skills: empty
        ? {'can': [], 'wants': []}
        : {
            'can': [
              {'id': 'design', 'code': 'design', 'name': 'Дизайн'},
              {'id': 'events', 'code': 'events', 'name': 'Организация событий'},
            ],
            'wants': [
              {'id': 'python', 'code': 'python', 'name': 'Python'},
            ],
          },
  );
  final id = userJson['id'] as String;
  const city = {
    'id': 'city-moscow',
    'code': 'moscow',
    'name': 'Москва',
    'timezone': 'Europe/Moscow',
  };
  server.route(
    (options) => switch (options.path) {
      '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
      '/api/v1/university/cities' => jsonBody(200, {
        'items': [city],
      }),
      '/api/v1/university/faculties' => jsonBody(200, {
        'items': [_place('faculty-economics', 'Факультет экономики')],
      }),
      '/api/v1/university/dormitories' => jsonBody(200, {
        'items': [_place('dorm-dubki', 'Общежитие № 3')],
      }),
      final path when path == reputationPath(id) => jsonBody(
        200,
        reputationJson(id, rating: empty ? null : 4.67),
      ),
      '/api/v1/me/emails' => jsonBody(200, [
        {
          'id': 'address',
          'email': userJson['email'],
          'kind': 'corporate',
          'verified_at': '2026-11-14T10:00:00Z',
        },
      ]),
      _ => problemBody(404, 'not_found'),
    },
  );
  return server;
}

Map<String, Object?> _place(String id, String name) => {
  'id': id,
  'city_id': 'city-moscow',
  'city_timezone': 'Europe/Moscow',
  'code': id,
  'name': name,
};
