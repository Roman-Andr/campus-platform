import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/offline_qr_meeting.dart';
import '../application/offline_qr_queue.dart';
import '../domain/qr_action.dart';
import 'offline_qr_screen.dart';

/// Entry alongside the existing QR and manual-code actions.
class OfflineQrEntry extends StatelessWidget {
  const OfflineQrEntry({
    required this.listingId,
    required this.interactionId,
    this.preferredAction,
    this.closeSheet = false,
    super.key,
  });

  final String listingId;
  final String interactionId;
  final QrAction? preferredAction;
  final bool closeSheet;

  @override
  Widget build(BuildContext context) {
    if (!supportsOfflineQr) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => openOfflineQr(
        context,
        listingId,
        interactionId,
        preferredAction: preferredAction,
        closeSheet: closeSheet,
      ),
      icon: const Icon(Icons.wifi_off_outlined),
      label: Text(context.l10n.offlineQrEntry),
    );
  }
}

/// Reopens saved meetings and scan results after an app restart.
class OfflineQrSavedButton extends ConsumerWidget {
  const OfflineQrSavedButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!supportsOfflineQr) return const SizedBox.shrink();
    final saved =
        ref.watch(offlineQrSavedMeetingsProvider).asData?.value ?? const {};
    final scanned =
        ref.watch(offlineQrScannedMeetingsProvider).asData?.value ?? const [];
    final meetings = {
      ...scanned,
      for (final entry in saved.entries)
        if (entry.value.actions.isNotEmpty) entry.key,
    };
    if (meetings.isEmpty) return const SizedBox.shrink();
    final l = context.l10n;
    return IconButton(
      tooltip: l.offlineQrTitle,
      icon: const Icon(Icons.qr_code_2),
      onPressed: () async {
        final ids = await showModalBottomSheet<(String, String)>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: ListView(
              padding: CampusSpace.page,
              shrinkWrap: true,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l.offlineQrTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final ids in meetings)
                  ListTile(
                    title: Text(saved[ids]?.title ?? l.offlineQrSavedScan),
                    trailing: const ExcludeSemantics(
                      child: Icon(Icons.chevron_right),
                    ),
                    onTap: () => Navigator.pop(context, ids),
                  ),
              ],
            ),
          ),
        );
        if (ids != null && context.mounted) {
          await openOfflineQr(context, ids.$1, ids.$2);
        }
      },
    );
  }
}
