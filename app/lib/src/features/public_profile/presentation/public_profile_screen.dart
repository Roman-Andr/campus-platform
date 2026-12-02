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
import '../../complaints/presentation/complaint_form.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../profile/application/my_profile.dart';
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
            ReportContentButton(
              type: ComplaintTargetType.profile,
              id: other.id,
            ),
        ],
      ),
      body: switch (profile) {
        AsyncValue(value: final value?) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(headmanAffiliationsProvider(userId));
            ref.invalidate(publicProfileProvider(userId));
            await ref.read(publicProfileProvider(userId).future);
          },
          child: _ProfileView(value),
        ),
        AsyncValue(:final error?) => ApiErrorView(
          error: error,
          message: privacyFailureMessage,
          onRetry: () => ref.invalidate(publicProfileProvider(userId)),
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
    final photo = profile.photoUrl;
    final counters = profile.counters;
    final rating = profile.rating;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: CampusSpace.page,
      children: [
        Row(
          key: const Key('public-profile-header'),
          children: [
            CampusAvatar(
              label: profile.name,
              image: photo == null ? null : NetworkImage(photo),
            ),
            const SizedBox(width: CampusSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    accountKindLabel(l10n, profile.accountKind),
                    key: const Key('public-profile-type'),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (profile.limited) ...[
          const SizedBox(height: CampusSpace.md),
          InlineNotice(
            key: const Key('public-profile-limited'),
            message: l10n.publicProfileLimited,
          ),
        ],
        SectionHeading(title: l10n.publicProfileRating),
        Text(
          rating == null
              ? l10n.publicProfileFewReviews
              : l10n.publicProfileRatingValue(
                  ratingText(l10n, rating),
                  profile.ratingCount,
                ),
          key: const Key('public-profile-rating'),
        ),
        if (counters != null) ...[
          SectionHeading(title: l10n.publicProfileCounters),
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
        if (profile.tags.isNotEmpty) ...[
          SectionHeading(title: l10n.publicProfileTags),
          Wrap(
            key: const Key('public-profile-tags'),
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.sm,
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
        if (!profile.limited) ...[
          SectionHeading(title: l10n.publicProfileDetails),
          _Details(profile),
          SectionHeading(title: l10n.profileSkills),
          _Skills(label: l10n.profileSkillsCan, names: profile.canSkills),
          _Skills(label: l10n.profileSkillsWants, names: profile.wantsSkills),
        ],
        HeadmanAffiliations(userId: profile.id),
        const SizedBox(height: CampusSpace.sm),
        ListTile(
          key: const Key('public-profile-reviews'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.rate_review_outlined),
          title: Text(l10n.profileReviews),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AppRoutes.userReviewsOf(profile.id)),
        ),
      ],
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.label, required this.value, super.key});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CampusSpace.xs),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text('$value', style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details(this.profile);

  final PublicProfile profile;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final details = profile.details;
    if (details == null) {
      return profile.detailsHidden
          ? InlineNotice(
              key: const Key('public-profile-details-hidden'),
              message: l10n.publicProfileDetailsHidden,
            )
          : Text(
              l10n.publicProfileDetailsEmpty,
              key: const Key('public-profile-details-empty'),
            );
    }
    final course = details.course;
    return Column(
      key: const Key('public-profile-details'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Line(label: l10n.profileCity, value: details.city),
        _Line(
          label: l10n.profileFaculty,
          value: details.faculty,
          affiliation: details.facultyAffiliation,
        ),
        _Line(
          label: l10n.profileDormitory,
          value: details.dormitory ?? l10n.profileNoDormitory,
          affiliation: details.dormitoryAffiliation,
        ),
        if (course != null)
          _Line(
            label: l10n.profileCourse,
            value: l10n.profileCourseValue(course),
          ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.affiliation});

  final String label;
  final String value;
  final AffiliationState? affiliation;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CampusSpace.xs),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value),
        if (affiliation != null) AffiliationStatus(state: affiliation),
      ],
    ),
  );
}

class _Skills extends StatelessWidget {
  const _Skills({required this.label, required this.names});

  final String label;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CampusSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: CampusSpace.xs),
          if (names.isEmpty)
            Text(l10n.profileSkillsNone)
          else
            Wrap(
              spacing: CampusSpace.sm,
              runSpacing: CampusSpace.sm,
              children: [for (final name in names) Chip(label: Text(name))],
            ),
        ],
      ),
    );
  }
}
