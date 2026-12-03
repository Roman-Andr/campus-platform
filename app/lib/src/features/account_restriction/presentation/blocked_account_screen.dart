import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart' show AppealTarget;
import '../../../core/api/api_failure_message.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../account_deletion/presentation/account_deletion_screen.dart';
import '../application/account_restriction_check.dart';

class BlockedAccountScreen extends ConsumerStatefulWidget {
  const BlockedAccountScreen({super.key});

  @override
  ConsumerState<BlockedAccountScreen> createState() =>
      _BlockedAccountScreenState();
}

class _BlockedAccountScreenState extends ConsumerState<BlockedAccountScreen> {
  bool _signingOut = false;

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    try {
      await ref.read(authServiceProvider).signOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _openAction(String location) async {
    await context.push<void>(location);
    if (mounted && ref.read(accountRestrictionProvider) != null) {
      await ref.read(accountRestrictionCheckProvider.notifier).check();
    }
  }

  @override
  Widget build(BuildContext context) {
    final revoked = ref.watch(revokedAccountRestrictionProvider);
    final restriction = revoked ?? ref.watch(accountRestrictionProvider);
    final check = ref.watch(accountRestrictionCheckProvider);
    final actionsAllowed =
        revoked == null && restriction != null && !check.requiresVerification;
    final l = context.l10n;
    if (restriction == null && !check.requiresVerification) {
      return const AccountAccessLoadingScreen();
    }

    return PopScope(
      canPop: false,
      child: FlowScaffold(
        title: restriction == null
            ? l.accountAccessCheckTitle
            : l.accountBlockTitle,
        icon: Icons.lock_outline,
        automaticallyImplyLeading: false,
        footer: revoked != null
            ? [
                FilledButton(
                  onPressed:
                      ref.watch(authStatusProvider).value ==
                          AuthenticationStatus.unauthenticated
                      ? () {
                          ref
                              .read(revokedAccountRestrictionProvider.notifier)
                              .update(null);
                          context.go(AppRoutes.signIn);
                        }
                      : null,
                  child: Text(l.accountBlockSignInAction),
                ),
              ]
            : [
                if (actionsAllowed)
                  FilledButton(
                    onPressed: _signingOut
                        ? null
                        : () => _openAction(switch (restriction.decisionId) {
                            final id? => AppRoutes.appealsDecisionOf(id),
                            null => AppRoutes.appealsFor(
                              AppealTarget.accountBlock,
                            ),
                          }),
                    child: Text(l.appealOpenDecision),
                  ),
                BusyAction(
                  label: l.accountBlockCheck,
                  busy: check.checking,
                  onPressed: _signingOut
                      ? null
                      : ref
                            .read(accountRestrictionCheckProvider.notifier)
                            .check,
                ),
                if (actionsAllowed)
                  OutlinedButton(
                    onPressed: _signingOut || check.checking
                        ? null
                        : () => _openAction(AppRoutes.blockedAccountDeletion),
                    child: Text(l.accountDeletionTitle),
                  ),
                OutlinedButton(
                  onPressed: _signingOut ? null : _signOut,
                  child: Text(l.signOut),
                ),
              ],
        children: [
          if (restriction == null)
            Text(l.accountAccessCheckBody)
          else ...[
            FormSection(
              title: l.accountBlockReason,
              child: Text(
                restriction.reason.isEmpty
                    ? l.accountBlockReasonUnavailable
                    : restriction.reason,
              ),
            ),
            FormSection(
              title: l.accountBlockEnd,
              child: Text(_end(l, restriction)),
            ),
            Text(
              revoked == null ? l.accountBlockBody : l.accountBlockSignInBody,
            ),
            if (actionsAllowed) ...[
              OutlinedButton.icon(
                onPressed: _signingOut
                    ? null
                    : () => _openAction(AppRoutes.blockedDataExports),
                icon: const Icon(Icons.archive_outlined),
                label: Text(l.dataExportTitle),
              ),
              const AccountDeletionBanner(),
            ],
          ],
          if (check.failure case final failure? when revoked == null)
            InlineNotice(
              tone: NoticeTone.error,
              message: l.accountBlockCheckFailed(apiFailureMessage(l, failure)),
            ),
        ],
      ),
    );
  }

  String _end(AppLocalizations l, AccountRestriction restriction) {
    final endsAt = restriction.endsAt;
    if (endsAt == null) return l.accountBlockIndefinite;
    var zone = restriction.cityTimezone ?? 'UTC';
    try {
      cityLocation(zone);
    } on tz.LocationNotFoundException {
      zone = 'UTC';
    }
    return formatCityTime(
      endsAt,
      timezone: zone,
      city: zone,
      l10n: l,
      includeDate: true,
      alwaysShowZone: true,
    );
  }
}

class AccountAccessLoadingScreen extends StatelessWidget {
  const AccountAccessLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
