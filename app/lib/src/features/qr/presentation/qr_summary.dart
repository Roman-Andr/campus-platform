import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/l10n/l10n.dart';
import '../application/offline_qr_queue.dart';
import '../application/qr_providers.dart';
import '../domain/qr_availability.dart';
import 'confirmation_code_screen.dart';
import 'offline_qr_entry.dart';
import 'qr_camera.dart';
import 'qr_presenter_screen.dart';
import 'qr_scanner_screen.dart';

void _openConfirmation(BuildContext context, String path, bool closeSheet) {
  final router = GoRouter.of(context);
  if (closeSheet) Navigator.of(context).pop();
  unawaited(router.push<void>(path));
}

/// Confirmation options for an accepted interaction.
///
/// One participant presses "show", the other one presses "scan"; the server
/// rejects everybody else (ТЗ п. 5.1.1, модуль 5, пункт 1).
class QrConfirmationSummary extends ConsumerWidget {
  const QrConfirmationSummary({
    required this.item,
    required this.kind,
    this.closeSheet = false,
    super.key,
  });

  final InteractionOutput item;

  /// Kind of the listing the interaction belongs to.
  final String kind;
  final bool closeSheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final offline = supportsOfflineQr && !ref.watch(networkStatusProvider);
    if (qrInteractionState(kind, item) != QrInteractionState.available) {
      return const SizedBox.shrink();
    }
    final canShowQr = canPresentMeetingQr(ref);
    final canScanQr = ref.watch(meetingQrScannerProvider);
    return Card(
      key: Key('qr-confirmation-${item.id}'),
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.qr_code_2,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.qrConfirmationTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (canShowQr || canScanQr)
              Text(
                kind == 'purchase' ? l.purchaseQrHint : l.qrConfirmationHint,
              ),
            if (offline || (canShowQr && !canScanQr)) Text(l.offlineQrHint),
            const SizedBox(height: 8),
            if (canShowQr || canScanQr || offline)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (canShowQr)
                    FilledButton.icon(
                      key: Key('qr-show-${item.id}'),
                      onPressed: () => _openConfirmation(
                        context,
                        qrShowPath(item.listingId, item.id),
                        closeSheet,
                      ),
                      icon: const Icon(Icons.qr_code_2, size: 18),
                      label: Text(l.qrShowOpen),
                    ),
                  if (canScanQr)
                    OutlinedButton.icon(
                      key: Key('qr-scan-${item.id}'),
                      onPressed: () => _openConfirmation(
                        context,
                        qrScanPath(item.listingId, item.id),
                        closeSheet,
                      ),
                      icon: const Icon(Icons.qr_code_scanner, size: 18),
                      label: Text(l.qrScanOpen),
                    ),
                  if (offline)
                    OfflineQrEntry(
                      listingId: item.listingId,
                      interactionId: item.id,
                      closeSheet: closeSheet,
                    ),
                ],
              ),
            const SizedBox(height: 8),
            ConfirmationCodeActions(item: item, closeSheet: closeSheet),
          ],
        ),
      ),
    );
  }
}

/// Camera-free entry points for either participant of the current step.
class ConfirmationCodeActions extends StatelessWidget {
  const ConfirmationCodeActions({
    required this.item,
    this.action = QrAction.completion,
    this.closeSheet = false,
    super.key,
  });

  final InteractionOutput item;
  final QrAction action;
  final bool closeSheet;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final presenting in [true, false])
          OutlinedButton(
            onPressed: () => _openConfirmation(
              context,
              confirmationCodePath(
                item.listingId,
                item.id,
                presenting: presenting,
                action: action,
              ),
              closeSheet,
            ),
            child: Text(
              presenting ? l.confirmationCodeShow : l.confirmationCodeEnter,
            ),
          ),
      ],
    );
  }
}
