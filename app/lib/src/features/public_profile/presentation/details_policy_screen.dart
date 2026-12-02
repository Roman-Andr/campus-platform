import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../profile/application/my_profile.dart';
import '../application/public_profile.dart';
import '../domain/public_profile.dart';
import 'public_profile_labels.dart';

/// Who sees the dormitory, faculty and course of the signed-in user.
///
/// The choice is shown as selected only after the server confirms it; a
/// failed request keeps the old choice and shows a localized error. The
/// idempotency key of a failed change is reused when the user retries it.
class DetailsPolicyScreen extends ConsumerStatefulWidget {
  const DetailsPolicyScreen({super.key});

  @override
  ConsumerState<DetailsPolicyScreen> createState() =>
      _DetailsPolicyScreenState();
}

class _DetailsPolicyScreenState extends ConsumerState<DetailsPolicyScreen> {
  bool _busy = false;
  String? _error;
  DetailsPolicy? _failedPolicy;
  String? _idempotencyKey;

  Future<void> _save(DetailsPolicy policy) async {
    if (_busy) return;
    if (ref.read(detailsPolicyControllerProvider).value == policy) return;
    if (_failedPolicy != policy) {
      _idempotencyKey = const Uuid().v7();
      _failedPolicy = policy;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(detailsPolicyControllerProvider.notifier)
          .set(policy, idempotencyKey: _idempotencyKey!);
      if (!mounted) return;
      ref.invalidate(myProfileProvider);
      setState(() {
        _failedPolicy = null;
        _idempotencyKey = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = privacyFailureMessage(context.l10n, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final policy = ref.watch(detailsPolicyControllerProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.detailsPolicyTitle)),
      body: switch (policy) {
        AsyncValue(value: final current?) => _body(l10n, current),
        AsyncValue(:final error?) => ApiErrorView(
          error: error,
          message: privacyFailureMessage,
          onRetry: () => ref.invalidate(detailsPolicyControllerProvider),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _body(AppLocalizations l10n, DetailsPolicy current) => ListView(
    padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
    children: [
      Padding(padding: CampusSpace.page, child: Text(l10n.detailsPolicyIntro)),
      RadioGroup<DetailsPolicy>(
        groupValue: current,
        onChanged: (value) {
          if (!_busy && value != null) unawaited(_save(value));
        },
        child: Column(
          children: [
            for (final option in DetailsPolicy.values)
              RadioListTile<DetailsPolicy>(
                key: ValueKey('details-policy-${option.name}'),
                value: option,
                enabled: !_busy,
                title: Text(detailsPolicyLabel(l10n, option)),
                subtitle: Text(detailsPolicyHint(l10n, option)),
              ),
          ],
        ),
      ),
      if (_error != null)
        Padding(
          padding: CampusSpace.page,
          child: InlineNotice(
            key: const Key('details-policy-error'),
            tone: NoticeTone.error,
            message: _error!,
            action: _failedPolicy == null
                ? null
                : TextButton(
                    key: const Key('details-policy-retry'),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_save(_failedPolicy!)),
                    child: Text(l10n.errorRetry),
                  ),
          ),
        ),
      if (_busy)
        const Padding(
          padding: CampusSpace.page,
          child: Center(child: CircularProgressIndicator()),
        ),
    ],
  );
}
