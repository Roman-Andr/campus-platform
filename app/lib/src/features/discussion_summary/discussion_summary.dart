import 'dart:async';

import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/api/interceptors.dart';
import '../../core/l10n/l10n.dart';

final _personMarker = RegExp(r'\[P\d+\]');

String restoreSummaryNames(SummaryOutput summary) =>
    summary.text.replaceAllMapped(
      _personMarker,
      (match) => summary.names[match[0]] ?? match[0]!,
    );

class DiscussionSummaryButton extends ConsumerStatefulWidget {
  const DiscussionSummaryButton({
    required this.objectId,
    required this.source,
    super.key,
  });

  final String objectId;
  final SummarySource source;

  @override
  ConsumerState<DiscussionSummaryButton> createState() =>
      _DiscussionSummaryButtonState();
}

class _DiscussionSummaryButtonState
    extends ConsumerState<DiscussionSummaryButton> {
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _summarize() async {
    final cancel = CancelToken();
    final l10n = context.l10n;
    setState(() => _cancel = cancel);
    try {
      final result = await ref
          .read(campusApiProvider)
          .ai
          .summarizeDiscussion(
            body: SummaryRequest(
              source: widget.source,
              objectId: widget.objectId,
              language: Localizations.localeOf(context).languageCode == 'ru'
                  ? SummaryLanguage.ru
                  : SummaryLanguage.en,
            ),
            cancelToken: cancel,
            options: Options(extra: {readOnlyRequest: true})
              ..disableRetry = true,
          );
      if (!mounted) return;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.discussionSummary),
            scrollable: true,
            content: SelectableText(restoreSummaryNames(result)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.discussionSummaryClose),
              ),
            ],
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      final message = switch (failure) {
        ProblemFailure(code: ProblemCode.aiConsentRequired) =>
          l10n.discussionSummaryConsent,
        ProblemFailure(code: ProblemCode.aiQuotaExceeded) =>
          l10n.discussionSummaryQuota,
        ProblemFailure(
          code: ProblemCode.aiUnavailable || ProblemCode.chatSummaryUnavailable,
        ) =>
          l10n.discussionSummaryUnavailable,
        _ => apiFailureMessage(l10n, error),
      };
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _cancel = null);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _cancel == null ? _summarize : null,
    icon: _cancel == null
        ? const Icon(Icons.notes)
        : const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
    label: Text(context.l10n.discussionSummary),
  );
}
