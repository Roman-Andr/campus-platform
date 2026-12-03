import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../../../core/realtime/realtime_status_view.dart';
import '../../../core/router/app_router.dart';
import '../../profile/application/my_profile.dart';
import '../../profile/application/profile_reputation.dart';
import '../../profile/presentation/profile_reputation_section.dart';
import '../../public_profile/application/public_profile.dart';
import '../../public_profile/domain/public_profile.dart';
import '../application/review.dart';
import '../domain/review.dart';
import 'review_view.dart';

/// The published reviews about a user: revealed and not hidden ones only.
///
/// The server paginates the list by a cursor; the loaded pages are kept while
/// more are requested, and a realtime publication about a review or its
/// answer reloads the first page. The times are shown in the city zone of the
/// signed-in user (#44), the only one the profile knows.
class ProfileReviewsScreen extends ConsumerStatefulWidget {
  const ProfileReviewsScreen({required this.userId, super.key});

  final String userId;

  @override
  ConsumerState<ProfileReviewsScreen> createState() =>
      _ProfileReviewsScreenState();
}

class _ProfileReviewsScreenState extends ConsumerState<ProfileReviewsScreen> {
  bool _loadingMore = false;
  String? _moreError;

  UserReviewsProvider get _provider => userReviewsProvider(widget.userId);

  Future<void> _refresh() async {
    setState(() => _moreError = null);
    ref.invalidate(profileReputationProvider(widget.userId));
    ref.invalidate(publicProfileProvider(widget.userId));
    await ref.read(_provider.notifier).sync();
  }

  Future<void> _more() async {
    if (_loadingMore) return;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    try {
      await ref.read(_provider.notifier).more();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _moreError = reviewFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final me = ref.watch(myProfileProvider).value;
    final own = me != null && me.id == widget.userId;
    final reviews = ref.watch(_provider);
    final page = reviews.asData?.value;
    final published = page?.items.where(reviewIsPublic);
    final profile = me != null && !own
        ? ref.watch(publicProfileProvider(widget.userId)).asData?.value
        : null;
    final timezone = me?.cityTimezone;
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((place) => place.id == me?.cityId)
        .firstOrNull
        ?.name;
    final deviceLocation = ref.watch(reviewDeviceLocationProvider);
    String cityTime(DateTime instant) => reviewTimeLabel(
      l,
      instant,
      timezone: timezone,
      city: city,
      deviceLocation: deviceLocation,
    );
    final loaded = page != null;
    return FlowScaffold(
      title: own ? l.profileReviewsTitle : l.profileParticipantReviewsTitle,
      titleInAppBar: true,
      contentPadding: CampusSpace.page,
      pinFooter: true,
      wrapBody: loaded ? (body) => RealtimeStatusBanner(child: body) : null,
      onRefresh: loaded ? _refresh : null,
      footer: [
        if (reviews.hasError)
          FilledButton(
            onPressed: () => ref.invalidate(_provider),
            child: Text(l.errorRetry),
          )
        else if (page?.nextPage != null)
          BusyAction(
            key: const Key('profile-reviews-more'),
            busy: _loadingMore,
            label: _moreError == null ? l.profileReviewsMore : l.errorRetry,
            onPressed: () => unawaited(_more()),
          ),
      ],
      children: [
        if (profile != null) _ReviewsProfile(profile: profile),
        if (loaded) ...[
          if (own) Text(l.profileReviewsIntro),
          if (published == null || published.isEmpty)
            InlineNotice(
              key: const Key('profile-reviews-empty'),
              message: l.profileReviewsEmpty,
              leadingIcon: Icons.chat_bubble_outline,
              liveRegion: false,
            )
          else ...[
            SectionHeading(title: l.profileReviewsPublishedTitle),
            for (final review in published)
              ReviewView(
                key: Key('profile-review-${review.id}'),
                review: review,
                cityTime: cityTime,
                showOwner: true,
                reportable: me != null && review.authorId != me.id,
              ),
          ],
          if (_moreError case final error?)
            InlineNotice(
              key: const Key('profile-reviews-error'),
              message: error,
              tone: NoticeTone.error,
            ),
          if (me != null && !own)
            ProfileReputationSection(userId: widget.userId),
        ] else if (reviews case AsyncError(:final error))
          InlineNotice(
            message: reviewFailureMessage(l, error),
            tone: NoticeTone.error,
          )
        else
          LinearProgressIndicator(semanticsLabel: l.profileReviews),
      ],
    );
  }
}

class _ReviewsProfile extends ConsumerWidget {
  const _ReviewsProfile({required this.profile});

  final PublicProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = profile.limited ? null : profile.photoUrl;
    return AccentSurface(
      onTap: () => context.push(AppRoutes.userProfileOf(profile.id)),
      child: DefaultTextStyle.merge(
        style: Theme.of(context).textTheme.titleMedium,
        child: AuthorRow(
          avatarRadius: CampusSpace.xl,
          data: AuthorViewData(
            name: profile.name,
            detail: context.l10n.profileReviewsPublishedSubtitle,
            redactedLabel: context.l10n.publicProfileTitle,
            image: photo == null
                ? null
                : ref.watch(photoImageProvider)(
                    photo,
                    cacheKey: 'review-profile:${profile.id}:$photo',
                  ),
          ),
          trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        ),
      ),
    );
  }
}
