import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/flow_scaffold.dart';
import '../../../core/design_system/patterns/metadata.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/presentation/listing_photos.dart';
import '../domain/qr_action.dart';

/// The same reading column and keyboard-aware actions for confirmation flows.
class ConfirmationFlowScaffold extends StatelessWidget {
  const ConfirmationFlowScaffold({
    required this.title,
    required this.children,
    this.actions = const [],
    this.footer = const [],
    this.wrapBody,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final List<Widget> footer;
  final Widget Function(Widget body)? wrapBody;

  @override
  Widget build(BuildContext context) => FlowScaffold(
    title: title,
    titleStyle: Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.w700),
    appBarActions: actions,
    pinFooter: true,
    footer: [
      for (final action in footer)
        Padding(
          padding: const EdgeInsets.only(bottom: CampusSpace.xs),
          child: action,
        ),
    ],
    wrapBody: wrapBody,
    children: children,
  );
}

/// A titled surface whose content can grow with text and available space.
class ConfirmationSurface extends StatelessWidget {
  const ConfirmationSurface({
    required this.children,
    this.highlight = false,
    super.key,
  });

  final List<Widget> children;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    color: highlight ? Theme.of(context).colorScheme.surfaceContainer : null,
    child: Padding(
      padding: CampusSpace.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: children,
      ),
    ),
  );
}

/// Public listing context. The caller supplies any authorized counterpart.
class ConfirmationContextCard extends StatelessWidget {
  const ConfirmationContextCard({
    required this.title,
    this.step,
    this.listing,
    this.details,
    super.key,
  });

  final String title;
  final String? step;
  final ListingOutput? listing;
  final Widget? details;

  @override
  Widget build(BuildContext context) => ConfirmationSurface(
    highlight: true,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: CampusSpace.md,
        children: [
          if (listing?.previewUrl case final url? when url.isNotEmpty)
            SizedBox.square(
              dimension: CampusSpace.xl * 2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  CampusGeometry.controlRadius,
                ),
                child: ListingPreview(listing: listing!),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: CampusSpace.xs,
              children: [
                if (step case final step?)
                  StatusLabel(data: StatusViewData(label: step)),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                ?details,
              ],
            ),
          ),
        ],
      ),
    ],
  );
}

class MeetingConfirmationContext extends StatelessWidget {
  const MeetingConfirmationContext({
    required this.listing,
    required this.action,
    this.item,
    this.viewerId,
    super.key,
  });

  final ListingOutput listing;
  final QrAction action;
  final InteractionOutput? item;
  final String? viewerId;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final interaction = item;
    final String? other;
    if (viewerId == null || interaction == null) {
      other = null;
    } else if (viewerId == listing.authorId) {
      other = interaction.participantName;
    } else if (viewerId == interaction.participantId) {
      other = listing.authorName;
    } else {
      other = null;
    }
    return ConfirmationContextCard(
      listing: listing,
      title: listing.title,
      step: switch (action) {
        QrAction.loanHandover => l.confirmationCodeHandover,
        QrAction.loanReturn => l.confirmationCodeReturn,
        QrAction.completion
            when listing.kind == 'giveaway' || listing.kind == 'exchange' =>
          l.confirmationCodeHandover,
        QrAction.completion => l.meetingTitle,
      },
      details: other == null
          ? null
          : Row(
              spacing: CampusSpace.xs,
              children: [
                const ExcludeSemantics(
                  child: Icon(Icons.person_outline, size: CampusSpace.md),
                ),
                Expanded(child: Text(other)),
              ],
            ),
    );
  }
}

class ConfirmationTimeNotice extends StatelessWidget {
  const ConfirmationTimeNotice({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) => InlineNotice(
    message: message,
    leadingIcon: Icons.schedule,
    liveRegion: false,
    tone: NoticeTone.warning,
  );
}
