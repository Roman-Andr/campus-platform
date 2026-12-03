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
Future<String?> showInteractionCancellationDialog(
  BuildContext context, {
  required InteractionCancellationPreview preview,
  required String title,
  required String description,
  required String keepLabel,
  required String confirmLabel,
  String? subject,
}) {
  final form = GlobalKey<FormState>();
  var reason = '';
  return showCampusDialog<String>(
    context: context,
    builder: (context) {
      final l = context.l10n;
      return AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Form(
          key: form,
          child: Column(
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
              InteractionReasonField(
                fieldKey: const Key('interaction-cancel-reason'),
                onChanged: (value) => reason = value.trim(),
                label: l.interactionCancelOptionalReason,
                hint: l.interactionCancelReasonVisibility,
                maxLength: preview.reasonMaxLength,
                validator: (_) => reason.runes.length > preview.reasonMaxLength
                    ? l.listingCancelReasonTooLong(preview.reasonMaxLength)
                    : null,
              ),
            ],
          ),
        ),
        actions: _cancellationActions(
          context,
          keepLabel: keepLabel,
          confirmLabel: confirmLabel,
          keepKey: const Key('interaction-cancel-keep'),
          confirmKey: const Key('interaction-cancel-confirm'),
          onConfirm: () {
            if (form.currentState!.validate()) {
              Navigator.of(context).pop(reason);
            }
          },
        ),
      );
    },
  );
}

List<Widget> _cancellationActions(
  BuildContext context, {
  required String keepLabel,
  required String confirmLabel,
  required Key keepKey,
  required Key confirmKey,
  required VoidCallback? onConfirm,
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
/// final say. Live purchases can also be cancelled after fixation.
bool listingCanBeCancelled(ListingOutput listing) =>
    listing.kind != 'publication' &&
    (listing.status == ListingStatus.active ||
        listing.status == ListingStatus.busy) &&
    (!isPurchase(listing) ||
        purchaseStageOf(listing) == PurchaseStage.collecting ||
        purchaseStageOf(listing) == PurchaseStage.fixed);

/// Checks cancellation eligibility and asks for an optional explanation.
Future<String?> participantCancellationReason(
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
  final l = context.l10n;
  final reason = await showInteractionCancellationDialog(
    context,
    preview: preview,
    title: l.interactionCancelTitle,
    description: l.interactionCancelBody,
    keepLabel: l.interactionCancelKeep,
    confirmLabel: preview.requiresApproval
        ? l.purchaseLeaveRequest
        : l.interactionCancelConfirm,
  );
  if (reason == null || !context.mounted) throw const CancellationDismissed();
  return reason.isEmpty ? null : reason;
}

typedef ListingCancellation = ({String reason, bool refundsConfirmed});

/// Asks for a cancellation reason and any required refund confirmation.
Future<ListingCancellation?> showListingCancellationDialog(
  BuildContext context, {
  required ListingCancellationPreview preview,
  String initialReason = '',
}) => showCampusDialog<ListingCancellation>(
  context: context,
  builder: (context) => _ListingCancellationDialog(
    preview: preview,
    initialReason: initialReason,
  ),
);

class _ListingCancellationDialog extends StatefulWidget {
  const _ListingCancellationDialog({
    required this.preview,
    required this.initialReason,
  });

  final String initialReason;

  final ListingCancellationPreview preview;

  @override
  State<_ListingCancellationDialog> createState() =>
      _ListingCancellationDialogState();
}

class _ListingCancellationDialogState
    extends State<_ListingCancellationDialog> {
  final _form = GlobalKey<FormState>();
  late final _reason = TextEditingController(text: widget.initialReason);
  bool _refundsConfirmed = false;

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
            if (preview.refundsRequired) ...[
              InlineNotice(
                message: l.purchaseRefundWarning,
                tone: NoticeTone.warning,
              ),
              CheckboxListTile(
                key: const Key('purchase-refunds-confirmed'),
                contentPadding: EdgeInsets.zero,
                value: _refundsConfirmed,
                onChanged: (value) =>
                    setState(() => _refundsConfirmed = value ?? false),
                title: Text(l.purchaseRefundConfirmed),
              ),
            ],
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
        onConfirm: preview.refundsRequired && !_refundsConfirmed
            ? null
            : () {
                if (!(_form.currentState?.validate() ?? false)) return;
                Navigator.of(context).pop((
                  reason: _reason.text.trim(),
                  refundsConfirmed: _refundsConfirmed,
                ));
              },
      ),
    );
  }
}
