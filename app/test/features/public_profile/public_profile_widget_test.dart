import 'dart:async';

import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/complaints/presentation/complaint_form.dart';
import 'package:campus/src/features/profile/presentation/profile_screen.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'public_profile_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePublicProfileApi api;

  setUp(() => api = FakePublicProfileApi());

  Future<ProviderContainer> open(
    WidgetTester tester,
    String location, {
    AppLanguage language = AppLanguage.english,
  }) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(AppSettings(language: language)),
      overrides: [publicProfileApiProvider.overrideWithValue(api)],
    );
    container.read(appRouterProvider).go(location);
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('a full profile shows every field of module 2, item 2', (
    tester,
  ) async {
    await open(tester, AppRoutes.userProfileOf(otherUserId));

    expect(api.profileCalls, [otherUserId]);
    expect(find.text('Мария Петрова'), findsOneWidget);
    expect(find.text('Student'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('public-profile-reviews')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('4.6 of 5 · ratings: 7'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Cancelled after acceptance'), findsOneWidget);
    expect(find.text('Late cancellations'), findsOneWidget);
    expect(find.text('No-shows'), findsOneWidget);
    expect(find.text('Punctual: 5'), findsOneWidget);
    expect(find.byKey(const Key('public-profile-details')), findsOneWidget);
    expect(find.text('Economics'), findsOneWidget);
    expect(find.text('Dubki'), findsOneWidget);
    expect(find.text('Year 2'), findsOneWidget);
    expect(find.text('Guitar'), findsOneWidget);
    expect(find.byKey(const Key('public-profile-limited')), findsNothing);
    expect(find.textContaining('@'), findsNothing);
  });

  testWidgets('hidden details are announced, not shown', (tester) async {
    api.profile = const PublicProfile(
      id: otherUserId,
      firstName: 'Мария',
      lastName: 'Петрова',
      accountKind: AccountKind.employee,
      limited: false,
      ratingCount: 2,
      detailsHidden: true,
      details: ProfileDetails(city: 'Hidden city', faculty: 'Hidden faculty'),
    );
    await open(tester, AppRoutes.userProfileOf(otherUserId));

    expect(find.text('Employee'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('public-profile-details-hidden')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text(
        'The dormitory, faculty and year are hidden by privacy settings.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('public-profile-details')), findsNothing);
    expect(find.text('Too few reviews yet'), findsOneWidget);
    expect(find.textContaining('Hidden '), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('Hidden (city|faculty)')),
      findsNothing,
    );
  });

  testWidgets('a graduate shows only the name, label, rating and reviews', (
    tester,
  ) async {
    api.profile = graduateProfile();
    await open(tester, AppRoutes.userProfileOf(otherUserId));

    expect(find.text('Олег Смирнов'), findsOneWidget);
    expect(find.text('Graduate'), findsOneWidget);
    expect(find.byKey(const Key('public-profile-limited')), findsOneWidget);
    expect(find.text('4.9 of 5 · ratings: 10'), findsOneWidget);
    expect(find.byKey(const Key('public-profile-completed')), findsNothing);
    expect(find.byKey(const Key('public-profile-tags')), findsNothing);
    expect(find.byKey(const Key('public-profile-details')), findsNothing);
    expect(
      find.byKey(const Key('public-profile-details-hidden')),
      findsNothing,
    );
    expect(find.text('Skills'), findsNothing);
    expect(find.byKey(const Key('public-profile-reviews')), findsOneWidget);
  });

  testWidgets('report is available for another member only', (tester) async {
    final container = await open(tester, AppRoutes.userProfileOf(otherUserId));
    final actions = find.byKey(const Key('public-profile-actions'));
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.byType(ComplaintForm), findsOneWidget);
    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();

    api.profile = PublicProfile(
      id: userJson['id']! as String,
      firstName: 'Иван',
      lastName: 'Иванов',
      accountKind: AccountKind.student,
      limited: false,
      ratingCount: 0,
    );
    container
        .read(appRouterProvider)
        .go(AppRoutes.userProfileOf(api.profile.id));
    await tester.pumpAndSettle();
    expect(actions, findsNothing);
  });

  testWidgets('an access failure replaces previously visible details', (
    tester,
  ) async {
    await open(tester, AppRoutes.userProfileOf(otherUserId));
    expect(find.text('Economics'), findsOneWidget);

    api.readError = forbidden();
    unawaited(
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Economics'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('the profile is localized in Russian', (tester) async {
    api.profile = graduateProfile();
    await open(
      tester,
      AppRoutes.userProfileOf(otherUserId),
      language: AppLanguage.russian,
    );

    expect(find.text('Выпускник'), findsOneWidget);
    expect(find.text('4,9 из 5 · оценок: 10'), findsOneWidget);
  });

  testWidgets('the details policy is saved only after the server confirms', (
    tester,
  ) async {
    await open(tester, AppRoutes.detailsPolicy);

    expect(
      find.text('Who sees my dormitory, faculty and year'),
      findsOneWidget,
    );
    expect(find.text('All students'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('details-policy-related')));
    await tester.pumpAndSettle();

    expect(api.policy, DetailsPolicy.related);
    final call = api.updateCalls.single;
    expect(call.userId, userJson['id']);
    expect(call.key, isNotEmpty);
    expect(find.byKey(const Key('details-policy-error')), findsNothing);
  });

  testWidgets(
    'a refused change keeps the old choice and retries with one key',
    (tester) async {
      api.updateError = forbidden();
      await open(tester, AppRoutes.detailsPolicy);

      await tester.tap(find.byKey(const ValueKey('details-policy-related')));
      await tester.pumpAndSettle();

      expect(api.policy, DetailsPolicy.students);
      expect(find.byKey(const Key('details-policy-error')), findsOneWidget);
      expect(
        find.text("You don't have access to this action."),
        findsOneWidget,
      );
      final selected = tester.widget<RadioGroup<DetailsPolicy>>(
        find.byType(RadioGroup<DetailsPolicy>),
      );
      expect(selected.groupValue, DetailsPolicy.students);

      api.updateError = null;
      await tester.tap(find.byKey(const Key('details-policy-retry')));
      await tester.pumpAndSettle();

      expect(api.policy, DetailsPolicy.related);
      expect(api.updateCalls.map((call) => call.key).toSet(), hasLength(1));
      expect(find.byKey(const Key('details-policy-error')), findsNothing);
    },
  );

  testWidgets('the details policy screen is localized in Russian', (
    tester,
  ) async {
    await open(tester, AppRoutes.detailsPolicy, language: AppLanguage.russian);

    expect(find.text('Кто видит общежитие, факультет и курс'), findsOneWidget);
    expect(find.text('Только участники общих взаимодействий'), findsOneWidget);
  });

  testWidgets('the own profile links to the policy and the public page', (
    tester,
  ) async {
    await open(tester, AppRoutes.profile);
    final scroll = find.descendant(
      of: find.byType(ProfileScreen),
      matching: find.byType(Scrollable),
    );
    final policy = find.byKey(const Key('profile-details-policy'));
    await tester.scrollUntilVisible(policy, 300, scrollable: scroll);
    await tester.ensureVisible(policy);
    await tester.pumpAndSettle();
    expect(find.text('All students'), findsOneWidget);
    await tester.tap(policy);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('details-policy-related')),
      findsOneWidget,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    final preview = find.byKey(const Key('profile-public-preview'));
    await tester.scrollUntilVisible(preview, -300, scrollable: scroll);
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(api.profileCalls, [userJson['id']]);
  });
}
