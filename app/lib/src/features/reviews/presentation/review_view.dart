import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../translation/presentation/translatable_text.dart';
import '../domain/review.dart';
import 'review_interaction_header.dart';

/// A review returned to its author or already published for this viewer.
class ReviewView extends StatelessWidget {
  const ReviewView({
    required this.review,
    required this.cityTime,
    this.title,
    this.showOwner = false,
    this.reportable = false,
    this.ownDraft = false,
    super.key,
  });

  final ReviewOutput review;
  final String Function(DateTime instant) cityTime;
  final String? title;
  final bool showOwner;
  final bool reportable;
  final bool ownDraft;

  @override
  Widget build(BuildContext context) {
    final published = reviewIsPublic(review);
    if (review.hidden || (!published && !ownDraft)) {
      return const SizedBox.shrink();
    }

    final l = context.l10n;
    final theme = Theme.of(context);
    final typography = theme.textTheme;
    final colors = theme.colorScheme;
    final reply = published ? reviewReplyOf(review) : null;
    return Card(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: CampusSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.sm,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: CampusSpace.xs,
                    children: [
                      if (title case final heading?)
                        Text(heading, style: typography.titleMedium),
                      if (showOwner)
                        Text(review.authorName, style: typography.titleMedium),
                      ScopeBadge(
                        label: reviewScenarioName(l, review.kind),
                        icon: reviewScenarioIcon(review.kind),
                      ),
                      ScopeBadge(
                        label: cityTime(review.createdAt),
                        icon: Icons.event_outlined,
                      ),
                    ],
                  ),
                ),
                if (reportable && published)
                  ReportContentButton(
                    type: ComplaintTargetType.review,
                    id: review.id,
                  ),
              ],
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: CampusSpace.sm,
              runSpacing: CampusSpace.xs,
              children: [
                ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var star = 1; star <= 5; star++)
                        Icon(
                          star <= review.rating
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: CampusSpace.lg,
                          color: colors.primary,
                        ),
                    ],
                  ),
                ),
                Text(
                  l.reviewRatingOf(review.rating),
                  style: typography.labelLarge,
                ),
                if (published)
                  StatusLabel(
                    data: StatusViewData(label: l.reviewPublishedLabel),
                  ),
              ],
            ),
            if (review.text case final text?)
              TranslatableText(
                original: text,
                objectId: review.id,
                source: TranslationSource.review,
              ),
            if (review.tags.isNotEmpty)
              Wrap(
                spacing: CampusSpace.sm,
                runSpacing: CampusSpace.xs,
                children: [
                  for (final name in reviewTagNames(l, review.tags))
                    StatusLabel(data: StatusViewData(label: name)),
                ],
              ),
            if (reply != null)
              ReviewReplyView(reviewId: review.id, reply: reply),
          ],
        ),
      ),
    );
  }
}

/// The single public answer of the addressee of a review.
class ReviewReplyView extends StatelessWidget {
  const ReviewReplyView({
    required this.reviewId,
    required this.reply,
    super.key,
  });

  final String reviewId;
  final ReviewReplyOutput reply;

  @override
  Widget build(BuildContext context) {
    return TranslatableText(
      original: reply.text,
      objectId: reviewId,
      source: TranslationSource.reviewReply,
      buildText: (context, text) => InlineNotice(
        key: const Key('review-reply'),
        title: context.l10n.reviewReplyBy(reply.authorName),
        message: text,
        leadingIcon: Icons.reply_outlined,
        liveRegion: false,
      ),
    );
  }
}
