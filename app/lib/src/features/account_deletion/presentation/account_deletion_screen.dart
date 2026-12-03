import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../application/account_deletion.dart';

class AccountDeletionScreen extends ConsumerStatefulWidget {
  const AccountDeletionScreen({super.key});

  @override
  ConsumerState<AccountDeletionScreen> createState() =>
      _AccountDeletionScreenState();
}

class _AccountDeletionScreenState extends ConsumerState<AccountDeletionScreen> {
  bool _busy = false;
  ApiFailure? _failure;

  Future<void> _confirm() async {
    final l = context.l10n;
    final confirmed = await showCampusDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.accountDeletionTitle),
        content: Text(l.accountDeletionConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.accountDeletionKeep),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.accountDeletionConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await ref.read(accountDeletionProvider.notifier).request();
    } on Object catch (error) {
      if (mounted) setState(() => _failure = ApiFailure.from(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountDeletionProvider);
    final l = context.l10n;
    final status = state.value;
    final error = _failure;
    final scheduled = status?.scheduledAt != null;
    return FlowScaffold(
      title: l.accountDeletionTitle,
      icon: Icons.person_remove_outlined,
      footer: [
        if (status != null && !scheduled)
          BusyAction(
            label: l.accountDeletionTitle,
            busy: _busy,
            onPressed: _busy ? null : _confirm,
          ),
      ],
      children: [
        Text(l.accountDeletionBody),
        if (state.isLoading) const Center(child: CircularProgressIndicator()),
        if (state.hasError) ...[
          _failureNotice(context, state.error!),
          OutlinedButton(
            onPressed: () => ref.invalidate(accountDeletionProvider),
            child: Text(l.errorRetry),
          ),
        ],
        if (scheduled) const AccountDeletionBanner(),
        if (error case ProblemFailure(
          code: ProblemCode.accountDeletionObligations,
          :final fieldErrors,
        ))
          FormSection(
            title: l.accountDeletionObligations,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in fieldErrors)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                    child: Text(_obligation(l, item)),
                  ),
              ],
            ),
          )
        else if (error != null)
          _failureNotice(context, error),
      ],
    );
  }
}

String _obligation(AppLocalizations l, FieldError item) => switch (item.code) {
  'issued_loan' => l.accountDeletionLoan(item.detail),
  'paid_purchase' => l.accountDeletionPurchase(item.detail),
  'open_dispute' => l.accountDeletionDispute(item.detail),
  _ => item.detail,
};

Widget _failureNotice(BuildContext context, Object error) => InlineNotice(
  tone: NoticeTone.error,
  message: apiFailureMessage(context.l10n, ApiFailure.from(error)),
);

class AccountDeletionBanner extends ConsumerStatefulWidget {
  const AccountDeletionBanner({super.key});

  @override
  ConsumerState<AccountDeletionBanner> createState() =>
      _AccountDeletionBannerState();
}

class _AccountDeletionBannerState extends ConsumerState<AccountDeletionBanner> {
  bool _busy = false;
  Object? _error;

  Future<void> _cancel() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(accountDeletionProvider.notifier).cancel();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(accountDeletionProvider).value;
    final scheduledAt = status?.scheduledAt?.toLocal();
    if (scheduledAt == null) return const SizedBox.shrink();
    final l = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final date = dates.formatMediumDate(scheduledAt);
    final time = dates.formatTimeOfDay(TimeOfDay.fromDateTime(scheduledAt));
    return SafeArea(
      bottom: false,
      child: Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(CampusSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                status!.postponed
                    ? l.accountDeletionDeferred(date, time)
                    : l.accountDeletionScheduled(date, time),
              ),
              TextButton(
                onPressed: _busy ? null : _cancel,
                child: Text(l.accountDeletionCancel),
              ),
              if (_error case final error?) _failureNotice(context, error),
            ],
          ),
        ),
      ),
    );
  }
}
