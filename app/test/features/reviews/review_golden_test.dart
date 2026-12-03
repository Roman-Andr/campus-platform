import 'dart:async';
import 'dart:io';

import 'package:campus/src/core/time/city_time.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';
import 'package:campus/src/features/reviews/application/review.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../public_profile/public_profile_fixtures.dart';
import 'fixtures.dart';
import 'profile_reviews_widget_test.dart' show FakeReviewsBackend, reviewsPath;
import 'review_helpers.dart';
import 'review_widget_test.dart' show FakeReviewBackend, reviewPath;

void main() {
  late MemoryImage lamp;
  late MemoryImage portrait;

  setUpAll(() async {
    final manrope = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      manrope.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await manrope.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    portrait = MemoryImage(
      File('test/features/profile/fixtures/public_portrait.jpg')
          .readAsBytesSync(),
    );
    lamp = MemoryImage(
      File('test/features/listings/fixtures/desk_lamp.jpg').readAsBytesSync(),
    );
  });

  for (final (name, remoteZone) in [
    for (final name in [
      'compose',
      'waiting',
      'conflict',
      'expired',
      'empty',
      'published',
      'reputation_dark',
      'reputation_explainer_dark',
      'compose_large_dark',
    ])
      (name, false),
    ('published', true),
    ('compose_large_dark', true),
  ]) {
    final suffix = remoteZone ? '_remote_zone' : '';
    final deviceZoneOverride = reviewDeviceLocationProvider.overrideWithValue(
      remoteZone ? tz.UTC : cityLocation('Europe/Moscow'),
    );
    testWidgets('$name$suffix review layout', (tester) async {
      final large = name == 'compose_large_dark';
      final dark = large || name.startsWith('reputation_');
      final settings = InMemorySettingsRepository(
        AppSettings(
          language: AppLanguage.russian,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        ),
      );
      tester.platformDispatcher.textScaleFactorTestValue = large ? 2 : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final size = Size(large ? 320 : 390, 844);
      if (name == 'empty' ||
          name == 'published' ||
          name.startsWith('reputation_')) {
        final backend = FakeReviewsBackend();
        if (name != 'empty') {
          backend.reviews.addAll([
            reviewJson(
              id: 'published-1',
              kind: 'exchange',
              authorName: 'Аня Морозова',
              text: 'Всё отлично: договорились быстро, встреча прошла вовремя.',
              publishedAt: '2026-11-21T12:00:00Z',
              tags: ['punctual'],
            ),
            reviewJson(
              id: 'published-2',
              kind: 'purchase',
              authorName: 'Саша Соколов',
              text: 'Вещь соответствовала описанию, рекомендую!',
              publishedAt: '2026-11-22T12:00:00Z',
            ),
          ]);
        }
        await open(
          tester,
          backend.reply,
          reviewsPath(),
          viewer: name == 'empty' ? reviewAuthorId : reviewParticipantId,
          photoImageFactory: (_, {required cacheKey}) => portrait,
          overrides: [
            deviceZoneOverride,
            publicProfileApiProvider.overrideWithValue(
              FakePublicProfileApi()
                ..profile = const PublicProfile(
                  id: reviewAuthorId,
                  firstName: 'Анна',
                  lastName: 'Морозова',
                  accountKind: AccountKind.student,
                  limited: false,
                  ratingCount: 7,
                  photoUrl: 'https://campus.test/portrait.jpg',
                ),
            ),
          ],
          size: size,
          settings: settings,
        );
      } else {
        final backend = FakeReviewBackend(
          kind: 'exchange',
          completedAt: DateTime.utc(2020, 2, 12, 15),
          windowClosesAt: name == 'expired'
              ? DateTime.utc(2020, 2, 26, 15)
              : DateTime.utc(2050, 2, 26, 15),
        );
        if (name == 'waiting') {
          backend
            ..canReview = false
            ..canEdit = true
            ..mine = reviewJson(
              text: 'Вещь как в описании, всё прошло вовремя.',
              kind: 'exchange',
            );
        }
        if (name == 'expired') backend.canReview = false;
        if (name == 'conflict') backend.writeProblem = 'review_exists';
        await open(
          tester,
          (options) => options.path == '/api/v1/listings/listing-1'
              ? jsonBody(200, {
                  ...backend.listing(),
                  'title': 'Настольная лампа',
                  'preview_url': 'https://campus.test/lamp.jpg',
                })
              : backend.reply(options),
          reviewPath,
          viewer: reviewAuthorId,
          size: size,
          settings: settings,
          photoImageFactory: (_, {required cacheKey}) => lamp,
          overrides: [deviceZoneOverride],
        );
        if (name == 'compose' || name == 'conflict' || large) {
          await tester.tap(find.byKey(const Key('review-star-4')));
          await tester.pump();
          for (final tag in ['punctual', 'item_as_described']) {
            final field = find.byKey(Key('review-tag-$tag'));
            await tester.ensureVisible(field);
            await tester.tap(field);
            await tester.pump();
          }
          if (name == 'conflict') {
            final submit = find.byKey(const Key('review-submit'));
            await tester.ensureVisible(submit);
            await tester.tap(submit);
            await settle(tester);
            await tester.ensureVisible(find.byKey(const Key('review-error')));
          }
        }
      }
      await tester.runAsync(() async {
        for (final image in [lamp, portrait]) {
          final stream = image.resolve(ImageConfiguration.empty);
          await stream.completer!.addListenerFuture();
        }
      });
      await settle(tester);
      if (name == 'reputation_explainer_dark') {
        final info = find.text('Из чего складывается рейтинг');
        await tester.ensureVisible(info);
        await tester.tap(info);
        await settle(tester);
        expect(find.text('Доверие в сообществе'), findsOneWidget);
      }
      if (large) {
        await tester.ensureVisible(find.text('Оставить отзыв'));
        await settle(tester);
        expect(
          find.text(
            '12.02.2020, 18:00${remoteZone ? ', Europe/Moscow, UTC+3' : ''}',
          ),
          findsOneWidget,
        );
      }
      if (name == 'published') {
        expect(
          find.text('20.11.2026, 15:00${remoteZone ? ', Moscow, UTC+3' : ''}'),
          findsNWidgets(2),
        );
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        name == 'reputation_explainer_dark'
            ? find.byType(Navigator).first
            : find.byType(Scaffold).last,
        matchesGoldenFile('goldens/$name$suffix.png'),
      );
      if (large) {
        final input = find.byKey(const Key('review-text'));
        await tester.ensureVisible(input);
        await tester.showKeyboard(input);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.enterText(input, 'Всё прошло вовремя.');
        final submit = find.byKey(const Key('review-submit'));
        await settle(tester);
        await tester.ensureVisible(submit);
        await settle(tester);
        expect(submit.hitTestable(), findsOneWidget);
        tester.view.resetViewInsets();
        tester.testTextInput.hide();
        await settle(tester);
        await tester.ensureVisible(submit);
        await settle(tester);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(Scaffold).last,
          matchesGoldenFile('goldens/compose_large_dark_footer.png'),
        );
      }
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
