import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/telegram/telegram_mini_app.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../account_emails/application/account_emails.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../affiliations/presentation/affiliation_screen.dart';
import '../../communities/community_screens.dart';
import '../../points/application/my_points.dart';
import '../../points/presentation/points_widgets.dart';
import '../../privacy/domain/privacy.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../public_profile/application/public_profile.dart';
import '../../public_profile/domain/public_profile.dart';
import '../../public_profile/presentation/public_profile_labels.dart';
import '../application/my_profile.dart';
import '../application/profile_photo.dart';
import '../application/profile_reputation.dart';
import '../application/skills.dart';
import 'profile_badges_section.dart';
import 'profile_layout.dart';
import 'profile_photo_editor.dart';
import 'profile_reputation_section.dart';
import 'telegram_bot_tile.dart';
import 'telegram_profile_tile.dart';

/// The signed-in user's own profile, with a way to change it.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profile = ref.watch(myProfileProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.profileTitle),
        actions: [
          IconButton(
            key: const Key('profile-settings'),
            icon: const Icon(Icons.settings_outlined),
            tooltip: l10n.settingsTitle,
            onPressed: () => context.push(AppRoutes.settings),
          ),
          if (profile.value != null)
            IconButton(
              key: const Key('profile-edit'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: l10n.profileEditTitle,
              onPressed: () => context.push(AppRoutes.profileEdit),
            ),
        ],
      ),
      body: switch (profile) {
        AsyncValue(value: final user?) => RefreshIndicator(
          onRefresh: () async {
            final reputation = profileReputationProvider(user.id);
            final publicProfile = publicProfileProvider(user.id);
            ref.invalidate(publicProfile);
            ref.invalidate(reputation);
            ref.invalidate(myProfileProvider);
            ref.invalidate(telegramBotStatusProvider(user.id));
            ref.invalidate(mySkillsProvider);
            ref.invalidate(myPhotoProvider);
            ref.invalidate(myPointsProvider);
            ref.invalidate(accountEmailsProvider);
            try {
              await Future.wait([
                ref.read(publicProfile.future),
                ref.read(reputation.future),
                ref.read(myProfileProvider.future),
                ref.read(mySkillsProvider.future),
                ref.read(myPhotoProvider.future),
                ref.read(accountEmailsProvider.future),
              ]);
            } on Object {
              // Keep the loaded profile visible during independent failures.
            }
          },
          child: SavedDataView(
            area: 'snapshot:profile',
            child: _ProfileDetails(user),
          ),
        ),
        AsyncValue(:final error?) => ApiErrorView(
          error: error,
          onRetry: () => ref.invalidate(myProfileProvider),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ProfileDetails extends ConsumerWidget {
  const _ProfileDetails(this.user);

  final UserOutput user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final telegram = ref.watch(telegramStatusProvider(user.id)).value;
    final bot = ref.watch(telegramBotStatusProvider(user.id)).value;
    final telegramInitData = ref.watch(telegramMiniAppProvider)?.initData;
    final photo = ref.watch(myPhotoProvider).value;
    final points = ref.watch(myPointsProvider).value;
    final badges = ref.watch(publicProfileProvider(user.id)).value;
    final emailConfirmed =
        ref
            .watch(accountEmailsProvider)
            .value
            ?.any((address) => address.kind == AddressOutputKind.corporate) ??
        false;
    final accountType = accountKindOf(user.accountType.toJson());
    final limited =
        accountType == AccountKind.alumni ||
        accountType == AccountKind.formerEmployee;
    return ProfilePage(
      children: [
        ProfileIdentity(
          key: const Key('profile-name'),
          name: '${user.firstName} ${user.lastName}'.trim(),
          accountType: Text(accountKindLabel(l10n, accountType)),
          portrait: ProfileAvatar(
            photo: photo,
            roundedSquare: true,
            radius: 52,
          ),
          emailConfirmed: emailConfirmed,
        ),
        if (limited) ...[
          InlineNotice(
            message: l10n.annualStatusRestricted,
            action: TextButton(
              onPressed: () => context.push(AppRoutes.annualStatus),
              child: Text(l10n.annualStatusTitle),
            ),
          ),
          InlineNotice(message: l10n.profileOwnLimited),
        ],
        _CampusDetails(user),
        const _Skills(),
        if (points != null) ProfilePointsTile(balance: points),
        ProfileReputationSection(
          key: const Key('profile-reputation'),
          userId: user.id,
        ),
        if (badges != null &&
            (badges.badges.isNotEmpty || badges.badgeProgress.isNotEmpty))
          ProfileBadgesSection(
            badges: badges.badges,
            progress: badges.badgeProgress,
          ),
        _ProfileLink(
          key: const Key('profile-reviews'),
          icon: Icons.chat_bubble_outline,
          label: l10n.profileReviews,
          onTap: () => context.push(AppRoutes.userReviewsOf(user.id)),
        ),
        _ProfileLink(
          key: const Key('profile-own-listings'),
          icon: Icons.inventory_2_outlined,
          label: l10n.listingsOwn,
          onTap: () => context.push(AppRoutes.ownListings),
        ),
        _ProfileLink(
          key: const Key('profile-favorites'),
          icon: Icons.favorite_border,
          label: l10n.favoritesTitle,
          onTap: () => context.push(AppRoutes.favorites),
        ),
        _ProfileLink(
          key: const Key('profile-personal-page'),
          icon: Icons.article_outlined,
          label: l10n.personalPageTitle,
          onTap: () => PersonalPageEntry.open(context, user.id),
        ),
        _ProfileLink(
          key: const Key('profile-page-subscriptions'),
          icon: Icons.subscriptions_outlined,
          label: l10n.pageSubscriptionsTitle,
          onTap: () => context.push(AppRoutes.pageSubscriptions),
        ),
        _ProfileLink(
          key: const Key('profile-settings-link'),
          icon: Icons.settings_outlined,
          label: l10n.settingsTitle,
          onTap: () => context.push(AppRoutes.settings),
        ),
        ProfileSurface(
          padding: EdgeInsets.zero,
          children: [
            ListTile(
              leading: const Icon(Icons.alternate_email),
              title: Text(l10n.profileEmail),
              subtitle: Text(user.email),
            ),
            ListTile(
              key: const Key('profile-emails'),
              leading: const Icon(Icons.mail_outline),
              title: Text(l10n.profileEmails),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.profileEmails),
            ),
            if (bot != null && (bot.enabled || bot.linked))
              TelegramBotTile(key: ValueKey(user.id), userId: user.id),
            if (telegram != null &&
                (telegram.linked ||
                    (telegram.enabled && telegramInitData?.isNotEmpty == true)))
              TelegramProfileTile(
                userId: user.id,
                linked: telegram.linked,
                initData: telegramInitData,
              ),
            ListTile(
              key: const Key('profile-public-preview'),
              leading: const Icon(Icons.visibility_outlined),
              title: Text(l10n.publicProfilePreview),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.userProfileOf(user.id)),
            ),
            ListTile(
              key: const Key('profile-complaints'),
              leading: const Icon(Icons.flag_outlined),
              title: Text(l10n.complaintsTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.complaints),
            ),
          ],
        ),
        ProfileSurface(
          padding: EdgeInsets.zero,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CampusSpace.md,
                CampusSpace.sm,
                CampusSpace.md,
                0,
              ),
              child: SectionHeading(title: l10n.profilePrivacy),
            ),
            ListTile(
              key: const Key('profile-message-policy'),
              leading: const Icon(Icons.forum_outlined),
              title: Text(l10n.messagePolicyTitle),
              subtitle: Text(
                messagePolicyLabel(
                  l10n,
                  userMessagePolicyOf(user.messagePolicy),
                ),
              ),
              onTap: () => context.push(AppRoutes.messagePolicy),
            ),
            ListTile(
              key: const Key('profile-details-policy'),
              leading: const Icon(Icons.school_outlined),
              title: Text(l10n.detailsPolicyTitle),
              subtitle: Text(
                detailsPolicyLabel(
                  l10n,
                  detailsPolicyOf(user.detailsPolicy.toJson()),
                ),
              ),
              onTap: () => context.push(AppRoutes.detailsPolicy),
            ),
            ListTile(
              key: const Key('profile-blocked-users'),
              leading: const Icon(Icons.shield_outlined),
              title: Text(l10n.blockedUsersTitle),
              onTap: () => context.push(AppRoutes.blockedUsers),
            ),
          ],
        ),
        if (accountType == AccountKind.student)
          _ProfileLink(
            key: const Key('profile-resources'),
            icon: Icons.meeting_room_outlined,
            label: l10n.bookingResources,
            onTap: () => context.push(AppRoutes.resources),
          ),
      ],
    );
  }
}

class _CampusDetails extends ConsumerWidget {
  const _CampusDetails(this.user);

  final UserOutput user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final cityId = user.cityId;
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((city) => city.id == cityId)
        .firstOrNull
        ?.name;
    final dormitory = cityId == null
        ? null
        : ref
              .watch(dormitoriesProvider(cityId))
              .value
              ?.where((place) => place.id == user.dormitoryId)
              .firstOrNull
              ?.name;
    final faculty = cityId == null
        ? null
        : ref
              .watch(facultiesProvider(cityId))
              .value
              ?.where((place) => place.id == user.facultyId)
              .firstOrNull
              ?.name;
    final course = user.course;

    return ProfileSurface(
      padding: EdgeInsets.zero,
      children: [
        ProfileFact(
          icon: Icons.school_outlined,
          label: l10n.profileFaculty,
          value: faculty,
          status: user.facultyId == null
              ? null
              : AffiliationStatus(
                  state: user.affiliationState(AreaKind.faculty),
                ),
          onTap: () => context.push(AppRoutes.affiliationOf(AreaKind.faculty)),
        ),
        ProfileFact(
          icon: Icons.apartment_outlined,
          label: l10n.profileDormitory,
          value: user.dormitoryId == null ? l10n.profileNoDormitory : dormitory,
          status: user.dormitoryId == null
              ? null
              : AffiliationStatus(
                  state: user.affiliationState(AreaKind.dormitory),
                ),
          onTap: () =>
              context.push(AppRoutes.affiliationOf(AreaKind.dormitory)),
        ),
        if (city != null)
          ProfileFact(
            icon: Icons.location_city_outlined,
            label: l10n.profileCity,
            value: city,
          ),
        if (course != null && hasCourse(user.accountType))
          ProfileFact(
            icon: Icons.timeline_outlined,
            label: l10n.profileCourse,
            value: l10n.profileCourseValue(course),
          ),
        if (user.canVerifyAffiliations) ...[
          ListTile(
            leading: const Icon(Icons.qr_code_scanner),
            title: Text(l10n.affiliationScan),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.affiliationScan),
          ),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text(l10n.affiliationRoster),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.affiliationRoster),
          ),
        ],
      ],
    );
  }
}

class _Skills extends ConsumerWidget {
  const _Skills();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final skills = ref.watch(mySkillsProvider);
    return ProfileSurface(
      title: l10n.profileSkills,
      icon: Icons.school_outlined,
      children: [
        if (skills.value case final value?) ...[
          ProfileSkillGroup(
            key: const Key('profile-skills-can'),
            label: l10n.profileSkillsCan,
            skills: value.can.map((tag) => tag.name),
          ),
          ProfileSkillGroup(
            key: const Key('profile-skills-wants'),
            label: l10n.profileSkillsWants,
            skills: value.wants.map((tag) => tag.name),
          ),
        ] else if (skills.error case final error?)
          InlineNotice(
            message: apiFailureMessage(l10n, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => ref.invalidate(mySkillsProvider),
              child: Text(l10n.errorRetry),
            ),
          )
        else
          LinearProgressIndicator(semanticsLabel: l10n.profileSkills),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('profile-skills-edit'),
            icon: const Icon(Icons.edit_outlined),
            label: Text(l10n.profileSkillsEdit),
            onPressed: () => context.push(AppRoutes.profileSkills),
          ),
        ),
      ],
    );
  }
}

class _ProfileLink extends StatelessWidget {
  const _ProfileLink({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ProfileSurface(
    padding: EdgeInsets.zero,
    children: [
      ListTile(
        leading: Icon(icon),
        title: Text(label, style: Theme.of(context).textTheme.titleMedium),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    ],
  );
}
