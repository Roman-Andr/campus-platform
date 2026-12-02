import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../profile/application/my_profile.dart';
import '../application/privacy.dart';
import '../domain/privacy.dart';
import 'privacy_labels.dart';

/// The incoming personal message policy of the signed-in user.
///
/// The choice is confirmed by the server before it is shown as selected; a
/// failed request keeps the old choice and shows a localized error. The
/// idempotency key of a failed change is reused when the user retries it.
class MessagePolicyScreen extends ConsumerStatefulWidget {
  const MessagePolicyScreen({super.key});

  @override
  ConsumerState<MessagePolicyScreen> createState() =>
      _MessagePolicyScreenState();
}

class _MessagePolicyScreenState extends ConsumerState<MessagePolicyScreen> {
  bool _busy = false;
  String? _error;
  MessagePolicy? _failedPolicy;
  String? _idempotencyKey;

  Future<void> _save(MessagePolicy policy) async {
    if (_busy) return;
    final current = ref.read(messagePolicyControllerProvider).value;
    if (current == policy) return;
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
          .read(messagePolicyControllerProvider.notifier)
          .set(policy, idempotencyKey: _idempotencyKey!);
      if (!mounted) return;
      ref.invalidate(myProfileProvider);
      setState(() {
        _error = null;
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
    final policy = ref.watch(messagePolicyControllerProvider);
    final current = policy.value;
    return FlowScaffold(
      title: l10n.messagePolicyTitle,
      children: [
        if (current != null) ...[
          if (_error case final error?)
            InlineNotice(
              key: const Key('policy-error'),
              message: error,
              tone: NoticeTone.error,
              action: _failedPolicy == null
                  ? null
                  : TextButton(
                      key: const Key('policy-retry'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_save(_failedPolicy!)),
                      child: Text(l10n.errorRetry),
                    ),
            ),
          if (_busy || policy.isLoading) const LinearProgressIndicator(),
          Card(
            margin: EdgeInsets.zero,
            child: RadioGroup<MessagePolicy>(
              groupValue: current,
              onChanged: (value) {
                if (value != null) unawaited(_save(value));
              },
              child: Column(
                children: [
                  for (final option in MessagePolicy.values)
                    RadioListTile<MessagePolicy>(
                      key: ValueKey('policy-${option.name}'),
                      enabled: !_busy,
                      value: option,
                      title: Text(messagePolicyLabel(l10n, option)),
                      subtitle: Text(messagePolicyHint(l10n, option)),
                    ),
                ],
              ),
            ),
          ),
          Text(l10n.messagePolicyIntro),
        ] else if (policy.error case final error?)
          ApiErrorView(
            error: error,
            message: privacyFailureMessage,
            onRetry: () => ref.invalidate(messagePolicyControllerProvider),
          )
        else
          const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
