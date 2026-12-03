import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../reviews/domain/review.dart' show reviewTagName;
import '../application/profile_reputation.dart';
import 'reputation_explainer.dart';
import 'reputation_rating.dart';

class ProfileReputationSection extends ConsumerWidget {
  const ProfileReputationSection({required this.userId, super.key});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final provider = profileReputationProvider(userId);
    final reputation = ref.watch(provider);
    return AccentSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: [
          Row(
            spacing: CampusSpace.sm,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.shield_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              Expanded(
                child: SectionHeading(title: l10n.profileReputationTitle),
              ),
            ],
          ),
          switch (reputation) {
            AsyncData(:final value) => _ReputationDetails(value),
            AsyncError(:final error) => InlineNotice(
              message: apiFailureMessage(l10n, error),
              tone: NoticeTone.error,
              action: TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(l10n.errorRetry),
              ),
            ),
            _ => LinearProgressIndicator(
              semanticsLabel: l10n.profileReputationTitle,
            ),
          },
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: ReputationExplainer(),
          ),
        ],
      ),
    );
  }
}

class _ReputationDetails extends StatelessWidget {
  const _ReputationDetails(this.value);

  final ProfileReputationOutput value;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rating = value.rating;
    final tags = value.tags ?? const <TagCountOutput>[];
    final ratingLabel = switch (value.ratingState) {
      ProfileReputationOutputRatingStateKnown(
        value: ProfileReputationOutputRatingStateValue.fewReviews,
      ) =>
        l10n.profileReputationFewRatings,
      ProfileReputationOutputRatingStateKnown(
        value: ProfileReputationOutputRatingStateValue.rated,
      )
          when rating != null =>
        l10n.profileReputationRating(rating),
      _ => l10n.profileReputationRatingUnavailable,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        ReputationRating(
          label: ratingLabel,
          rated:
              value.ratingState == ProfileReputationOutputRatingState.rated &&
              rating != null,
          countLabel: l10n.profileReputationRatingCount(value.ratingCount),
        ),
        if (value.completedInteractions != null || tags.isNotEmpty)
          const Divider(),
        if (value.completedInteractions case final completed?)
          Text(l10n.profileReputationCompleted(completed)),
        if (value.noShows case final noShows?)
          Text(l10n.profileReputationNoShows(noShows)),
        if (value.cancelledAfterAcceptance case final cancelled?)
          Text(l10n.profileReputationCancelled(cancelled)),
        if (value.lateCancellations case final lateCancellations?)
          Text(l10n.profileReputationLateCancellations(lateCancellations)),
        if (tags.isNotEmpty) ...[
          SectionHeading(title: l10n.profileReputationTags),
          Wrap(
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.xs,
            children: [
              for (final tag in tags)
                StatusLabel(
                  data: StatusViewData(
                    label: l10n.profileReputationTagCount(
                      reviewTagName(l10n, tag.tag),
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
