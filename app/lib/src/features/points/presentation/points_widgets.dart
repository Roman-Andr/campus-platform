import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/my_points.dart';
import '../domain/points.dart';

class ProfilePointsTile extends StatelessWidget {
  const ProfilePointsTile({required this.balance, super.key});

  final PointsBalance balance;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListTile(
      leading: const Icon(Icons.account_balance_wallet_outlined),
      title: Text(l.pointsTitle),
      subtitle: Text(l.pointsAvailable(formatPoints(l, balance.available))),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const PointsJournalScreen()),
      ),
    );
  }
}

class PointsSelectionNotice extends ConsumerWidget {
  const PointsSelectionNotice({
    required this.minutes,
    required this.payer,
    super.key,
  });

  final int minutes;
  final bool payer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final amount = formatPoints(l, minutes / 60);
    if (!payer) return InlineNotice(message: l.pointsSelectionEarn(amount));
    final state = ref.watch(myPointsProvider);
    final balance = state.value;
    return InlineNotice(
      message: [
        l.pointsSelectionReserve(amount),
        if (balance != null)
          l.pointsAvailable(formatPoints(l, balance.available)),
      ].join(' · '),
      action: state.hasError
          ? TextButton(
              onPressed: () => ref.invalidate(myPointsProvider),
              child: Text(l.errorRetry),
            )
          : null,
    );
  }
}

class PointsJournalScreen extends ConsumerStatefulWidget {
  const PointsJournalScreen({super.key});

  @override
  ConsumerState<PointsJournalScreen> createState() =>
      _PointsJournalScreenState();
}

class _PointsJournalScreenState extends ConsumerState<PointsJournalScreen> {
  String? _cursor;
  final _journal = <PointsOperationOutput>[];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final balance = ref.watch(myPointsProvider).value;
    final pageProvider = myPointOperationsProvider(_cursor);
    final page = ref.watch(pageProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.pointsJournal)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (balance != null)
            ListTile(
              title: Text(
                l.pointsAvailable(formatPoints(l, balance.available)),
              ),
              subtitle: Text(
                l.pointsBalanceSummary(
                  formatPoints(l, balance.balance),
                  formatPoints(l, balance.reserved),
                ),
              ),
            ),
          for (final entry in [..._journal, ...?page.value?.items])
            ListTile(
              key: ValueKey(entry.id),
              title: Text(pointsOperationTitle(l, entry)),
              subtitle: Text(
                MaterialLocalizations.of(context)
                    .formatMediumDate(entry.createdAt.toLocal()),
              ),
              trailing: Text(
                formatPoints(
                  l,
                  (entry.balanceDelta != 0
                          ? entry.balanceDelta
                          : entry.reservedDelta) /
                      2,
                  signed: true,
                ),
              ),
            ),
          if (page.isLoading) const LinearProgressIndicator(),
          if (page.hasError)
            ApiErrorView(
              error: page.error!,
              onRetry: () => ref.invalidate(pageProvider),
            ),
          if (_journal.isEmpty && page.value?.items.isEmpty == true)
            ListTile(title: Text(l.pointsJournalEmpty)),
          if (page.value case final loaded? when loaded.nextPage != null)
            TextButton(
              onPressed: () => setState(() {
                _journal.addAll(loaded.items);
                _cursor = loaded.nextPage;
              }),
              child: Text(l.pointsLoadMore),
            ),
        ],
      ),
    );
  }
}
