import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/consents.dart';
import 'consent_documents.dart';

class ConsentHistorySection extends ConsumerWidget {
  const ConsentHistorySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return FormSection(
      key: const Key('consent-history'),
      title: l10n.consentHistory,
      child: ref
          .watch(consentHistoryProvider)
          .when(
            skipLoadingOnRefresh: false,
            loading: () => LinearProgressIndicator(
              semanticsLabel: l10n.consentHistoryLoading,
            ),
            error: (error, _) => ApiErrorView(
              error: error,
              onRetry: () => ref.invalidate(consentHistoryProvider),
            ),
            data: (history) {
              final entries = history.page.items;
              if (entries.isEmpty) return Text(l10n.consentHistoryEmpty);
              final more = ref.read(consentHistoryProvider.notifier).more;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: CampusSpace.sm,
                children: [
                  for (var index = 0; index < entries.length; index++) ...[
                    if (index > 0) const Divider(),
                    _HistoryRow(entry: entries[index]),
                  ],
                  if (history.pageError case final error?)
                    InlineNotice(
                      tone: NoticeTone.error,
                      message: apiFailureMessage(l10n, error),
                      action: TextButton(
                        onPressed: more,
                        child: Text(l10n.errorRetry),
                      ),
                    )
                  else if (history.page.nextPage != null)
                    Align(
                      child: BusyAction(
                        label: l10n.listingsMore,
                        busy: history.busy,
                        onPressed: more,
                      ),
                    ),
                ],
              );
            },
          ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});

  final ConsentHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final date = DateFormat.yMd(l10n.localeName)
        .add_Hm()
        .format(entry.decidedAt.toLocal());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        Text(
          documentTitle(l10n, entry.kind),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Text(l10n.consentDocumentVersion(entry.version)),
        Text(
          entry.accepted
              ? l10n.consentHistoryAccepted
              : l10n.consentHistoryRevoked,
        ),
        Text(date),
      ],
    );
  }
}
