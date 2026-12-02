import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/l10n/l10n.dart';
import '../../profile/application/my_profile.dart';
import '../../public_profile/application/public_profile.dart';
import '../application/affiliations.dart';
import '../domain/affiliation.dart';
import 'affiliation_labels.dart';

/// The server returns only this person's confirmed claims in the headman's areas.
class HeadmanAffiliations extends ConsumerWidget {
  const HeadmanAffiliations({required this.userId, super.key});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viewer = ref.watch(myProfileProvider).value;
    if (viewer == null ||
        viewer.id == userId ||
        !viewer.canVerifyAffiliations) {
      return const SizedBox.shrink();
    }

    final l = context.l10n;
    final provider = headmanAffiliationsProvider(userId);
    return ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => InlineNotice(
            message: affiliationFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: Text(l.errorRetry),
            ),
          ),
          data: (claims) => claims.isEmpty
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeading(title: l.affiliationManagedClaims),
                    for (final claim in claims)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(affiliationAreaLabel(l, claim.kind)),
                        trailing: TextButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            barrierDismissible: false,
                            builder: (_) => _RevokeDialog(
                              userId: userId,
                              claimId: claim.claimId,
                            ),
                          ),
                          child: Text(l.affiliationRevoke),
                        ),
                      ),
                  ],
                ),
        );
  }
}

class _RevokeDialog extends ConsumerStatefulWidget {
  const _RevokeDialog({required this.userId, required this.claimId});

  final String userId;
  final String claimId;

  @override
  ConsumerState<_RevokeDialog> createState() => _RevokeDialogState();
}

class _RevokeDialogState extends ConsumerState<_RevokeDialog> {
  final _keys = MutationKeys();
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final reason = _reason.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(campusApiProvider)
          .affiliations
          .headmanRevokeAffiliation(
            userId: widget.userId,
            claimId: widget.claimId,
            body: AffiliationRevokeInput(reason: reason),
            options: Options(headers: {idempotencyKeyHeader: _keys.of(reason)}),
          );
      if (!mounted) return;
      _keys.done(reason);
      ref.invalidate(headmanAffiliationsProvider(widget.userId));
      ref.invalidate(affiliationMembersProvider);
      ref.invalidate(publicProfileProvider(widget.userId));
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final error = _error;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(l.affiliationRevoke),
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _reason,
                enabled: !_busy,
                maxLines: 3,
                decoration: InputDecoration(labelText: l.affiliationReason),
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.affiliationReasonRequired
                    : null,
              ),
              if (error != null)
                InlineNotice(
                  message: affiliationFailureMessage(l, error),
                  tone: NoticeTone.error,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(l.affiliationCancel),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(l.affiliationRevoke),
          ),
        ],
      ),
    );
  }
}
