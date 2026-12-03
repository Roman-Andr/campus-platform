import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../domain/review.dart';

/// Inputs for either a new review or an editable private review.
class ReviewComposer extends StatelessWidget {
  const ReviewComposer({
    required this.rating,
    required this.availableTags,
    required this.selectedTags,
    required this.controller,
    required this.textMaxLength,
    required this.busy,
    required this.onRatingChanged,
    required this.onTagChanged,
    super.key,
  });

  final int rating;
  final List<String> availableTags;
  final Set<String> selectedTags;
  final TextEditingController controller;
  final int textMaxLength;
  final bool busy;
  final ValueChanged<int> onRatingChanged;
  final void Function(String code, bool selected) onTagChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final large =
        MediaQuery.textScalerOf(context).scale(CampusSpace.md) > CampusSpace.lg;
    final pill = StadiumBorder(side: BorderSide(color: colors.outlineVariant));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        SectionHeading(title: l.reviewRatingLabel),
        Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (var star = 1; star <= 5; star++)
                Semantics(
                  selected: rating == star,
                  child: IconButton(
                    key: Key('review-star-$star'),
                    tooltip: l.reviewRatingOf(star),
                    onPressed: busy ? null : () => onRatingChanged(star),
                    color: colors.primary,
                    iconSize: CampusSpace.xl,
                    icon: Icon(
                      star <= rating
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (rating > 0)
          Center(
            child: StatusLabel(
              data: StatusViewData(
                label: l.reviewRatingOf(rating),
                tone: NoticeTone.warning,
              ),
            ),
          ),
        if (availableTags.isNotEmpty) ...[
          SectionHeading(title: l.reviewTagsLabel),
          if (large)
            for (final code in availableTags)
              Card(
                margin: EdgeInsets.zero,
                child: CheckboxListTile(
                  key: Key('review-tag-$code'),
                  title: Text(reviewTagName(l, code)),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: selectedTags.contains(code),
                  onChanged: busy
                      ? null
                      : (selected) => onTagChanged(code, selected ?? false),
                ),
              )
          else
            Wrap(
              spacing: CampusSpace.sm,
              runSpacing: CampusSpace.xs,
              children: [
                for (final code in availableTags)
                  FilterChip(
                    key: Key('review-tag-$code'),
                    label: Text(reviewTagName(l, code)),
                    shape: pill,
                    selectedColor: colors.secondaryContainer,
                    selected: selectedTags.contains(code),
                    onSelected: busy
                        ? null
                        : (selected) => onTagChanged(code, selected),
                  ),
              ],
            ),
        ],
        const SizedBox(height: CampusSpace.xs),
        if (large)
          ExcludeSemantics(
            child: Text(l.reviewTextLabel, style: theme.textTheme.titleMedium),
          ),
        Semantics(
          label: large ? l.reviewTextLabel : null,
          child: TextField(
            key: const Key('review-text'),
            controller: controller,
            maxLength: textMaxLength,
            maxLines: 3,
            readOnly: busy,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(
              labelText: large ? null : l.reviewTextLabel,
              hintText: l.reviewTextPlaceholder,
              hintMaxLines: 2,
              floatingLabelBehavior: FloatingLabelBehavior.always,
              alignLabelWithHint: true,
            ),
          ),
        ),
      ],
    );
  }
}
