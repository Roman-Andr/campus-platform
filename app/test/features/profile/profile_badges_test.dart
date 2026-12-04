import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/generated/app_localizations.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/notifications/presentation/notification_settings_labels.dart';
import 'package:campus/src/features/profile/presentation/profile_badges_section.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final award = BadgeOutput(
    code: 'first_step',
    name: 'First Step',
    description: 'Complete your first interaction.',
    awardedAt: DateTime.utc(2026),
  );
  const progress = BadgeProgressOutput(
    code: 'mentor',
    name: 'Mentor',
    description: 'Teach skill lessons.',
    current: 9,
    target: 10,
  );

  test('profile output maps badge awards and owner progress', () {
    final json = {
      'id': 'owner',
      'first_name': 'Anna',
      'last_name': 'Petrova',
      'account_type': 'student',
      'limited': false,
      'photo': null,
      'skills': null,
      'details': null,
      'details_hidden': false,
      'reputation': {
        'user_id': 'owner',
        'rating_state': 'few_reviews',
        'rating_count': 0,
        'rating': null,
        'completed_interactions': 0,
        'no_shows': 0,
        'cancelled_after_acceptance': 0,
        'late_cancellations': 0,
        'tags': <Object?>[],
      },
      'badges': [award.toJson()],
      'badge_progress': [progress.toJson()],
    };
    final profile = PublicProfile.fromOutput(
      PublicProfileOutput.fromJson(json),
    );
    expect(profile.badges.single.code, 'first_step');
    expect(profile.badgeProgress.single.current, 9);

    json.remove('badge_progress');
    expect(
      PublicProfile.fromOutput(PublicProfileOutput.fromJson(json))
          .badgeProgress,
      isEmpty,
    );
  });

  testWidgets('earned badges and owner progress are visible in profile', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: ProfileBadgesSection(
            badges: [award],
            progress: const [progress],
          ),
        ),
      ),
    );
    expect(find.text('First Step'), findsOneWidget);
    expect(find.text('Mentor'), findsNothing);
    await tester.tap(find.text('Progress toward other badges'));
    await tester.pumpAndSettle();
    expect(find.text('Mentor'), findsOneWidget);
    expect(find.text('9 of 10'), findsOneWidget);
  });

  test(
    'the localized badge notification opens the signed-in profile',
    () async {
      const type = 'reputation.badge_awarded';
      final ru = await AppLocalizations.delegate.load(const Locale('ru'));
      expect(notificationTypeLabel(ru, type), 'Получение бейджа');
      expect(notificationRoute(type, const {}), AppRoutes.profile);
    },
  );
}
