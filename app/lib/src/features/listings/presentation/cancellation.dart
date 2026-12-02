import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../domain/purchase.dart';
import 'interaction_form_fields.dart';

/// The participant kept the interaction; action wrappers treat it as a
/// successful no-op so they do not refresh or show a success message.
class CancellationDismissed implements Exception {
  const CancellationDismissed();
}

/// The server's answer to whether the participant may cancel and whether
/// that would count as late.
Future<InteractionCancellationPreview> loadInteractionCancellationPreview(
  WidgetRef ref, {
  required String listingId,
  required String interactionId,
}) => ref
    .read(campusApiProvider)
    .listings
    .interactionCancellationPreview(
      listingId: listingId,
      interactionId: interactionId,
    );

/// Presents the server's cancellation consequences before a mutation.
Future<bool?> showInteractionCancellationDialog(
  BuildContext context, {
  required InteractionCancellationPreview preview,
  required String title,
  required String description,
  required String keepLabel,
  required String confirmLabel,
  String? subject,
}) => showCampusDialog<bool>(
  context: context,
  builder: (context) {
    final l = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: CampusSpace.sm,
        children: [
          if (subject != null)
            Text(subject, style: Theme.of(context).textTheme.titleMedium),
          Text(description),
          if (preview.late2)
            InlineNotice(
              message: l.interactionLateCancellation,
              tone: NoticeTone.warning,
              key: const Key('late-cancellation-warning'),
            ),
          if (preview.requiresApproval)
            InlineNotice(
              message: l.interactionCancellationApproval,
              tone: NoticeTone.warning,
              key: const Key('cancellation-approval-warning'),
            ),
        ],
      ),
      actions: _cancellationActions(
        context,
        keepLabel: keepLabel,
        confirmLabel: confirmLabel,
        keepKey: const Key('interaction-cancel-keep'),
        confirmKey: const Key('interaction-cancel-confirm'),
        onConfirm: () => Navigator.of(context).pop(true),
      ),
    );
  },
);

List<Widget> _cancellationActions(
  BuildContext context, {
  required String keepLabel,
  required String confirmLabel,
  required Key keepKey,
  required Key confirmKey,
  required VoidCallback onConfirm,
}) {
  final colors = Theme.of(context).colorScheme;
  return [
    TextButton(
      key: keepKey,
      onPressed: () => Navigator.of(context).pop(),
      child: Text(keepLabel),
    ),
    FilledButton(
      key: confirmKey,
      style: FilledButton.styleFrom(
        backgroundColor: colors.errorContainer,
        foregroundColor: colors.onErrorContainer,
      ),
      onPressed: onConfirm,
      child: Text(confirmLabel),
    ),
  ];
}

/// Whether the owner may cancel this listing at all; the server has the
/// final say, but hidden and fixed states should not offer the action.
bool listingCanBeCancelled(ListingOutput listing) =>
    listing.kind != 'publication' &&
    (listing.status == ListingStatus.active ||
        listing.status == ListingStatus.busy) &&
    (!isPurchase(listing) ||
        purchaseStageOf(listing) == PurchaseStage.collecting);

/// Warns a participant before a late cancellation and asks for confirmation.
///
/// A cancellation that is neither late nor approval-bound proceeds without a
/// dialog, exactly as before. A dismissed warning aborts the action.
Future<void> ensureParticipantCancellation(
  BuildContext context,
  WidgetRef ref, {
  required String listingId,
  required String interactionId,
}) async {
  final preview = await loadInteractionCancellationPreview(
    ref,
    listingId: listingId,
    interactionId: interactionId,
  );
  if (!context.mounted) throw const CancellationDismissed();
  if (!preview.allowed) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.l10n.listingTransitionConflict)),
    );
    throw const CancellationDismissed();
  }
  if (!preview.late2 && !preview.requiresApproval) return;
  final l = context.l10n;
  final confirmed = await showInteractionCancellationDialog(
    context,
    preview: preview,
    title: l.interactionCancelTitle,
    description: l.interactionCancelBody,
    keepLabel: l.interactionCancelKeep,
    confirmLabel: l.interactionCancelConfirm,
  );
  if (confirmed != true) throw const CancellationDismissed();
}

/// Asks the author for an optional or required cancellation reason.
///
/// Returns the trimmed reason, an empty string when the author confirmed
/// without one, or null when the dialog was dismissed.
Future<String?> showListingCancellationDialog(
  BuildContext context, {
  required ListingCancellationPreview preview,
}) => showCampusDialog<String>(
  context: context,
  builder: (context) => _ListingCancellationDialog(preview: preview),
);

class _ListingCancellationDialog extends StatefulWidget {
  const _ListingCancellationDialog({required this.preview});

  final ListingCancellationPreview preview;

  @override
  State<_ListingCancellationDialog> createState() =>
      _ListingCancellationDialogState();
}

class _ListingCancellationDialogState
    extends State<_ListingCancellationDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final preview = widget.preview;
    return AlertDialog(
      key: const Key('listing-cancellation-dialog'),
      scrollable: true,
      title: Text(l.listingCancelTitle),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.md,
          children: [
            Text(l.listingCancelBody),
            if (preview.acceptedInteractions > 0)
              InlineNotice(
                message: l.listingCancelAcceptedWarning(
                  preview.acceptedInteractions,
                ),
                tone: NoticeTone.warning,
                key: const Key('listing-cancel-accepted-warning'),
              ),
            InteractionReasonField(
              fieldKey: const Key('listing-cancel-reason'),
              controller: _reason,
              maxLength: preview.reasonMaxLength,
              label: l.listingCancelReason,
              hint: preview.reasonRequired
                  ? l.listingCancelReasonRequired
                  : null,
              validator: (value) {
                final text = (value ?? '').trim();
                if (preview.reasonRequired && text.isEmpty) {
                  return l.listingCancelReasonMissing;
                }
                if (text.length > preview.reasonMaxLength) {
                  return l.listingCancelReasonTooLong(preview.reasonMaxLength);
                }
                return null;
              },
            ),
          ],
        ),
      ),
      actions: _cancellationActions(
        context,
        keepLabel: l.listingCancelKeep,
        confirmLabel: l.listingCancelConfirm,
        keepKey: const Key('listing-cancel-keep'),
        confirmKey: const Key('listing-cancel-confirm'),
        onConfirm: () {
          if (!(_form.currentState?.validate() ?? false)) return;
          Navigator.of(context).pop(_reason.text.trim());
        },
      ),
    );
  }
}
