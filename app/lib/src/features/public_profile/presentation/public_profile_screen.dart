import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../affiliations/application/affiliations.dart';
import '../../affiliations/presentation/affiliation_screen.dart';
import '../../affiliations/presentation/headman_affiliations.dart';
import '../../communities/community_screens.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../profile/application/my_profile.dart';
import '../../profile/presentation/profile_badges_section.dart';
import '../../profile/presentation/profile_layout.dart';
import '../../profile/presentation/reputation_rating.dart';
import '../../reviews/domain/review.dart';
import '../application/public_profile.dart';
import '../domain/public_profile.dart';
import 'public_profile_labels.dart';

/// Another user's public profile, as the server shows it to the reader.
///
/// The server applies the owner's privacy settings and the limited profile
/// of graduates and former employees; the screen shows only what it gets.
/// The reviews open in their own paginated list.
class PublicProfileScreen extends ConsumerWidget {
  const PublicProfileScreen({required this.userId, super.key});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profile = ref.watch(publicProfileProvider(userId));
    final myId = ref.watch(myProfileProvider).value?.id;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.publicProfileTitle),
        actions: [
          if (profile.asData?.value case final other?
              when myId != null && other.id != myId)
            PopupMenuButton<ComplaintTargetType>(
              key: const Key('public-profile-actions'),
              popUpAnimationStyle: CampusMotion.reduced(context)
                  ? AnimationStyle.noAnimation
                  : null,
              onSelected: (type) => unawaited(
                openComplaintForm(context, type: type, id: other.id),
              ),
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: ComplaintTargetType.profile,
                  child: Row(
                    spacing: CampusSpace.sm,
                    children: [
                      const ExcludeSemantics(child: Icon(Icons.flag_outlined)),
                      Flexible(child: Text(l10n.complaintAction)),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      body: switch (profile) {
        AsyncValue(:final error?) => ApiErrorView(
          error: error,
          message: privacyFailureMessage,
          onRetry: () => ref.invalidate(publicProfileProvider(userId)),
        ),
        AsyncValue(value: final value?) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(headmanAffiliationsProvider(userId));
            ref.invalidate(publicProfileProvider(userId));
            try {
              await ref.read(publicProfileProvider(userId).future);
            } on Object {
              // Render the latest server failure instead of the old profile.
            }
          },
          child: _ProfileView(value),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ProfileView extends StatelessWidget {
  const _ProfileView(this.profile);

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final photo = profile.limited ? null : profile.photoUrl;
    return ProfilePage(
      children: [
        ProfileIdentity(
          key: const Key('public-profile-header'),
          name: profile.name,
          accountType: Text(
            accountKindLabel(l10n, profile.accountKind),
            key: const Key('public-profile-type'),
          ),
          portrait: ProfilePortrait(
            image: photo == null
                ? null
                : Image.network(
                    photo,
                    fit: BoxFit.cover,
                    semanticLabel: l10n.profilePhoto,
                    errorBuilder: (_, _, _) => const ExcludeSemantics(
                      child: Icon(
                        Icons.person_outline,
                        size: CampusGeometry.target,
                      ),
                    ),
                  ),
          ),
        ),
        ProfileSurface(
          padding: EdgeInsets.zero,
          children: [
            ListTile(
              leading: const Icon(Icons.article_outlined),
              title: Text(l10n.personalPageTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => PersonalPageEntry.open(context, profile.id),
            ),
          ],
        ),
        if (profile.limited)
          InlineNotice(
            key: const Key('public-profile-limited'),
            message: l10n.publicProfileLimited,
          )
        else ...[
          _Details(profile),
          ProfileSurface(
            title: l10n.profileSkills,
            icon: Icons.school_outlined,
            children: [
              ProfileSkillGroup(
                label: l10n.profileSkillsCan,
                skills: profile.canSkills,
              ),
              ProfileSkillGroup(
                label: l10n.profileSkillsWants,
                skills: profile.wantsSkills,
              ),
            ],
          ),
        ],
        _Reputation(profile),
        if (profile.badges.isNotEmpty)
          ProfileBadgesSection(badges: profile.badges),
        HeadmanAffiliations(userId: profile.id),
      ],
    );
  }
}

class _Reputation extends StatelessWidget {
  const _Reputation(this.profile);

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rating = profile.rating;
    final counters = profile.limited ? null : profile.counters;
    return ProfileSurface(
      children: [
        ListTile(
          key: const Key('public-profile-reviews'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.chat_bubble_outline),
          title: Text(
            l10n.profileReviews,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AppRoutes.userReviewsOf(profile.id)),
        ),
        Text(
          l10n.publicProfileRating,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        ReputationRating(
          labelKey: const Key('public-profile-rating'),
          label: rating == null
              ? l10n.publicProfileFewReviews
              : l10n.publicProfileRatingValue(
                  ratingText(l10n, rating),
                  profile.ratingCount,
                ),
          rated: rating != null,
          countLabel: rating == null
              ? l10n.profileReputationRatingCount(profile.ratingCount)
              : null,
        ),
        if (counters != null) ...[
          const Divider(),
          Text(
            l10n.publicProfileCounters,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          _Counter(
            key: const Key('public-profile-completed'),
            label: l10n.publicProfileCompleted,
            value: counters.completedInteractions,
          ),
          _Counter(
            key: const Key('public-profile-no-shows'),
            label: l10n.publicProfileNoShows,
            value: counters.noShows,
          ),
          _Counter(
            key: const Key('public-profile-cancelled'),
            label: l10n.publicProfileCancelledAfterAcceptance,
            value: counters.cancelledAfterAcceptance,
          ),
          _Counter(
            key: const Key('public-profile-late'),
            label: l10n.publicProfileLateCancellations,
            value: counters.lateCancellations,
          ),
        ],
        if (!profile.limited && profile.tags.isNotEmpty) ...[
          SectionHeading(title: l10n.publicProfileTags),
          Wrap(
            key: const Key('public-profile-tags'),
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.xs,
            children: [
              for (final tag in profile.tags)
                Chip(
                  label: Text(
                    l10n.publicProfileTagCount(
                      reviewTagName(l10n, tag.code),
                      tag.count,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.label, required this.value, super.key});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => Row(
    spacing: CampusSpace.sm,
    children: [
      Expanded(child: Text(label)),
      Text('$value', style: Theme.of(context).textTheme.titleMedium),
    ],
  );
}

class _Details extends StatelessWidget {
  const _Details(this.profile);

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (profile.detailsHidden) {
      return InlineNotice(
        key: const Key('public-profile-details-hidden'),
        message: l10n.publicProfileDetailsHidden,
      );
    }
    final details = profile.details;
    if (details == null) {
      return InlineNotice(
        key: const Key('public-profile-details-empty'),
        message: l10n.publicProfileDetailsEmpty,
      );
    }
    final course = details.course;
    final facultyAffiliation = details.facultyAffiliation;
    final dormitoryAffiliation = details.dormitoryAffiliation;
    return ProfileSurface(
      key: const Key('public-profile-details'),
      padding: EdgeInsets.zero,
      children: [
        ProfileFact(
          icon: Icons.school_outlined,
          label: l10n.profileFaculty,
          value: details.faculty,
          status: facultyAffiliation == null
              ? null
              : AffiliationStatus(state: facultyAffiliation),
        ),
        ProfileFact(
          icon: Icons.apartment_outlined,
          label: l10n.profileDormitory,
          value: details.dormitory ?? l10n.profileNoDormitory,
          status: dormitoryAffiliation == null
              ? null
              : AffiliationStatus(state: dormitoryAffiliation),
        ),
        ProfileFact(
          icon: Icons.location_city_outlined,
          label: l10n.profileCity,
          value: details.city,
        ),
        if (course != null)
          ProfileFact(
            icon: Icons.timeline_outlined,
            label: l10n.profileCourse,
            value: l10n.profileCourseValue(course),
          ),
      ],
    );
  }
}
