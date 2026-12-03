import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';

class ListingTrustDraft {
  ListingTrustDraft([ListingOutput? listing])
    : minimum = TextEditingController(
        text: listing == null || listing.trustMinCompleted == 0
            ? ''
            : listing.trustMinCompleted.toString(),
      ),
      noUncontestedNoShows = listing?.trustNoUncontestedNoShows ?? false;

  final TextEditingController minimum;
  bool noUncontestedNoShows;

  int get minimumCompleted => int.tryParse(minimum.text) ?? 0;

  int? get minimumForCreation =>
      minimumCompleted == 0 ? null : minimumCompleted;
  bool? get noShowsForCreation => noUncontestedNoShows ? true : null;

  int? minimumChange(ListingOutput initial) =>
      minimumCompleted == initial.trustMinCompleted ? null : minimumCompleted;

  bool? noShowsChange(ListingOutput initial) =>
      noUncontestedNoShows == initial.trustNoUncontestedNoShows
      ? null
      : noUncontestedNoShows;

  void dispose() => minimum.dispose();
}

class ListingTrustFields extends StatelessWidget {
  const ListingTrustFields({
    required this.draft,
    this.enabled = true,
    this.onChanged,
    super.key,
  });

  final ListingTrustDraft draft;
  final bool enabled;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FormSection(
      title: l.listingTrustTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: [
          ExcludeSemantics(child: Text(l.listingTrustMinimum)),
          Semantics(
            label: l.listingTrustMinimum,
            child: TextFormField(
              key: const Key('listing-trust-minimum'),
              controller: draft.minimum,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => onChanged?.call(),
              validator: (value) {
                if (value == null || value.isEmpty) return null;
                final minimum = int.tryParse(value);
                return minimum == null || minimum > 2147483647
                    ? l.listingEditorCheckField
                    : null;
              },
            ),
          ),
          FormField<bool>(
            initialValue: draft.noUncontestedNoShows,
            builder: (field) => SwitchListTile(
              key: const Key('listing-trust-no-shows'),
              contentPadding: EdgeInsets.zero,
              title: Text(l.listingTrustNoShows),
              value: field.value ?? false,
              onChanged: enabled
                  ? (value) {
                      draft.noUncontestedNoShows = value;
                      field.didChange(value);
                      onChanged?.call();
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class ListingTrustRequirements extends StatelessWidget {
  const ListingTrustRequirements({required this.listing, super.key});

  final ListingOutput listing;

  @override
  Widget build(BuildContext context) {
    final minimum = listing.trustMinCompleted;
    if (minimum == 0 && !listing.trustNoUncontestedNoShows) {
      return const SizedBox.shrink();
    }
    final l = context.l10n;
    return InlineNotice(
      message: [
        l.listingTrustTitle,
        if (minimum > 0) l.listingTrustMinimumValue(minimum),
        if (listing.trustNoUncontestedNoShows) l.listingTrustNoShows,
      ].join('\n'),
    );
  }
}

class ApplicantTrustSummary extends StatelessWidget {
  const ApplicantTrustSummary({required this.trust, super.key});

  final ApplicantTrust trust;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final rating = trust.rating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        Text(
          rating == null
              ? l.listingTrustFewReviews
              : l.listingTrustRating(rating.toDouble()),
        ),
        Text(l.listingTrustCompleted(trust.completedInteractions)),
        Text(l.listingTrustNoShowCount(trust.uncontestedNoShows)),
        if (!trust.meetsThreshold)
          StatusLabel(
            data: StatusViewData(
              label: l.listingTrustDoesNotMeet,
              tone: NoticeTone.warning,
            ),
          ),
      ],
    );
  }
}
