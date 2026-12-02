import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../affiliations/presentation/affiliation_screen.dart';
import '../../privacy/domain/privacy.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../public_profile/domain/public_profile.dart';
import '../../public_profile/presentation/public_profile_labels.dart';
import '../application/my_profile.dart';
import '../application/profile_reputation.dart';
import '../application/skills.dart';
import 'name_change_dialog.dart';
import 'profile_photo_editor.dart';
import 'profile_reputation_section.dart';

/// The signed-in user's own profile, with a way to change it.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final user = profile.value;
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
          if (user != null)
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
            ref.invalidate(reputation);
            ref.invalidate(myProfileProvider);
            try {
              await Future.wait([
                ref.read(reputation.future),
                ref.read(myProfileProvider.future),
              ]);
            } on Object {
              // The reputation section displays the request failure.
            }
          },
          child: _ProfileDetails(user),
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
    final cityId = user.cityId;
    String? nameOf(Iterable<(String, String)>? places, String? id) {
      for (final (placeId, name) in places ?? const <(String, String)>[]) {
        if (placeId == id) return name;
      }
      return null;
    }

    Iterable<(String, String)>? placesOf(
      AsyncValue<List<CityPlaceOut>> places,
    ) => places.value?.map((place) => (place.id, place.name));

    final cities = ref
        .watch(citiesProvider)
        .value
        ?.map((city) => (city.id, city.name));
    final dormitories = cityId == null
        ? null
        : placesOf(ref.watch(dormitoriesProvider(cityId)));
    final faculties = cityId == null
        ? null
        : placesOf(ref.watch(facultiesProvider(cityId)));
    final dormitory = user.dormitoryId == null
        ? l10n.profileNoDormitory
        : nameOf(dormitories, user.dormitoryId);
    final course = user.course;

    final nextChange = nextNameChange(user);
    final accountType = switch (user.accountType) {
      UserOutputAccountType.employee => l10n.profileAccountEmployee,
      UserOutputAccountType.alumni => l10n.profileAccountAlumni,
      UserOutputAccountType.formerEmployee => l10n.profileAccountFormerEmployee,
      _ => l10n.profileAccountStudent,
    };

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: ProfilePhotoEditor(),
        ),
        ListTile(
          key: const Key('profile-name'),
          leading: const Icon(Icons.person_outline),
          title: Text('${user.firstName} ${user.lastName}'),
          subtitle: Text(
            nextChange == null
                ? accountType
                : '$accountType\n'
                      '${l10n.profileNameNextChange(formatDate(context, nextChange))}',
          ),
          isThreeLine: nextChange != null,
          trailing: IconButton(
            key: const Key('profile-name-change'),
            icon: const Icon(Icons.drive_file_rename_outline),
            tooltip: l10n.profileNameChange,
            onPressed: nextChange != null
                ? null
                : () => showDialog<bool>(
                    context: context,
                    builder: (context) => NameChangeDialog(user: user),
                  ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.alternate_email),
          title: Text(l10n.profileEmail),
          subtitle: Text(user.email),
        ),
        ListTile(
          key: const Key('profile-emails'),
          leading: const Icon(Icons.mail_outline),
          title: Text(l10n.profileEmails),
          onTap: () => context.push(AppRoutes.profileEmails),
        ),
        const Divider(),
        _Detail(
          icon: Icons.location_city_outlined,
          label: l10n.profileCity,
          value: nameOf(cities, cityId),
        ),
        _Detail(
          icon: Icons.apartment_outlined,
          label: l10n.profileDormitory,
          value: dormitory,
          affiliation: user.dormitoryId == null
              ? null
              : AffiliationStatus(
                  state: user.affiliationState(AreaKind.dormitory),
                ),
          onTap: () =>
              context.push(AppRoutes.affiliationOf(AreaKind.dormitory)),
        ),
        _Detail(
          icon: Icons.school_outlined,
          label: l10n.profileFaculty,
          value: nameOf(faculties, user.facultyId),
          affiliation: user.facultyId == null
              ? null
              : AffiliationStatus(
                  state: user.affiliationState(AreaKind.faculty),
                ),
          onTap: () => context.push(AppRoutes.affiliationOf(AreaKind.faculty)),
        ),
        if (user.canVerifyAffiliations) ...[
          ListTile(
            leading: const Icon(Icons.qr_code_scanner),
            title: Text(l10n.affiliationScan),
            onTap: () => context.push(AppRoutes.affiliationScan),
          ),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text(l10n.affiliationRoster),
            onTap: () => context.push(AppRoutes.affiliationRoster),
          ),
        ],
        if (hasCourse(user.accountType))
          _Detail(
            icon: Icons.timeline_outlined,
            label: l10n.profileCourse,
            value: course == null ? null : l10n.profileCourseValue(course),
          ),
        const Divider(),
        const _Skills(),
        Padding(
          padding: CampusSpace.page,
          child: ProfileReputationSection(userId: user.id),
        ),
        const Divider(),
        ListTile(
          key: const Key('profile-reviews'),
          leading: const Icon(Icons.rate_review_outlined),
          title: Text(l10n.profileReviews),
          onTap: () => context.push(AppRoutes.userReviewsOf(user.id)),
        ),
        ListTile(
          key: const Key('profile-complaints'),
          leading: const Icon(Icons.flag_outlined),
          title: Text(l10n.complaintsTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AppRoutes.complaints),
        ),
        ListTile(
          key: const Key('profile-public-preview'),
          leading: const Icon(Icons.visibility_outlined),
          title: Text(l10n.publicProfilePreview),
          onTap: () => context.push(AppRoutes.userProfileOf(user.id)),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            l10n.profilePrivacy,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        ListTile(
          key: const Key('profile-message-policy'),
          leading: const Icon(Icons.forum_outlined),
          title: Text(l10n.messagePolicyTitle),
          subtitle: Text(
            messagePolicyLabel(l10n, userMessagePolicyOf(user.messagePolicy)),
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
    );
  }
}

/// Both skill lists of the profile, with a way to change them.
class _Skills extends ConsumerWidget {
  const _Skills();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final skills = ref.watch(mySkillsProvider).value;
    String names(List<SkillTagOutput>? tags) => tags == null
        ? '…'
        : tags.isEmpty
        ? l10n.profileSkillsNone
        : tags.map((tag) => tag.name).join(', ');
    return Column(
      children: [
        ListTile(
          title: Text(
            l10n.profileSkills,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          trailing: IconButton(
            key: const Key('profile-skills-edit'),
            icon: const Icon(Icons.edit_outlined),
            tooltip: l10n.profileSkillsEdit,
            onPressed: () => context.push(AppRoutes.profileSkills),
          ),
        ),
        ListTile(
          key: const Key('profile-skills-can'),
          leading: const Icon(Icons.handyman_outlined),
          title: Text(l10n.profileSkillsCan),
          subtitle: Text(names(skills?.can)),
        ),
        ListTile(
          key: const Key('profile-skills-wants'),
          leading: const Icon(Icons.lightbulb_outline),
          title: Text(l10n.profileSkillsWants),
          subtitle: Text(names(skills?.wants)),
        ),
      ],
    );
  }
}

/// One item of the profile; `null` [value] while it loads.
class _Detail extends StatelessWidget {
  const _Detail({
    required this.icon,
    required this.label,
    this.value,
    this.affiliation,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? affiliation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(label),
    subtitle: affiliation == null
        ? Text(value ?? '…')
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [if (value != null) Text(value!), affiliation!],
          ),
    onTap: onTap,
  );
}
