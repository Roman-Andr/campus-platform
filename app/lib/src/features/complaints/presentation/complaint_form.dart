import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/complaints.dart';
import 'complaint_labels.dart';

/// The visible text and metadata at the time the report was opened.
typedef ComplaintMessagePreview = ({
  String id,
  String text,
  String sentAt,
  int photoCount,
});

Future<void> openComplaintForm(
  BuildContext context, {
  required ComplaintTargetType type,
  required String id,
  ComplaintMessagePreview? message,
  List<ComplaintMessagePreview> otherMessages = const [],
}) async {
  final result = await Navigator.of(context, rootNavigator: true)
      .push<ComplaintOut>(
        MaterialPageRoute(
          builder: (_) => ComplaintForm(
            type: type,
            id: id,
            message: message,
            otherMessages: List.unmodifiable(otherMessages),
          ),
        ),
      );
  if (!context.mounted || result == null) return;
  final l = context.l10n;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(l.complaintSent(complaintStatusLabel(l, result.status))),
    ),
  );
}

class ReportContentButton extends StatelessWidget {
  const ReportContentButton({required this.type, required this.id, super.key});

  final ComplaintTargetType type;
  final String id;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.flag_outlined),
    tooltip: context.l10n.complaintAction,
    onPressed: () => unawaited(openComplaintForm(context, type: type, id: id)),
  );
}

class ComplaintForm extends ConsumerStatefulWidget {
  const ComplaintForm({
    required this.type,
    required this.id,
    this.message,
    this.otherMessages = const [],
    super.key,
  });

  final ComplaintTargetType type;
  final String id;
  final ComplaintMessagePreview? message;
  final List<ComplaintMessagePreview> otherMessages;

  @override
  ConsumerState<ComplaintForm> createState() => _ComplaintFormState();
}

class _ComplaintFormState extends ConsumerState<ComplaintForm> {
  late final _submission = ComplaintSubmission(
    ref.read(campusApiProvider).complaints,
  );
  final _comment = TextEditingController();
  Set<String> _selected = {};
  String? _reason;
  Object? _error;
  bool _sending = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send(
    List<PublicComplaintReasonOut> reasons,
    String language,
  ) async {
    final reason = _reason;
    if (_sending ||
        reason == null ||
        reason.isEmpty ||
        !reasons.any((entry) => entry.id == reason)) {
      return;
    }
    final comment = _comment.text.trim();
    final request = ComplaintInput(
      targetType: widget.type,
      targetId: widget.id,
      reasonId: reason,
      comment: comment.isEmpty ? null : comment,
      messageIds: widget.message == null
          ? null
          : [
              for (final message in widget.otherMessages)
                if (_selected.contains(message.id)) message.id,
            ],
    );
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final filed = await _submission.send(request);
      if (!mounted) return;
      ref.invalidate(myComplaintsProvider);
      Navigator.of(context).pop(filed);
    } on Object catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      final reasonInvalid =
          failure is ProblemFailure &&
          failure.code == ProblemCode.complaintReasonInvalid;
      setState(() {
        _error = failure;
        _sending = false;
        if (reasonInvalid) _reason = null;
      });
      if (reasonInvalid) ref.invalidate(complaintReasonsProvider(language));
    }
  }

  Future<void> _chooseMessages() async {
    final l = context.l10n;
    final selected = {..._selected};
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(l.complaintChooseMessages),
          content: SizedBox(
            width: CampusGeometry.readingWidth,
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ListView.builder(
              itemCount: widget.otherMessages.length,
              itemBuilder: (context, index) {
                final message = widget.otherMessages[index];
                return CheckboxListTile(
                  title: _MessagePreview(message),
                  value: selected.contains(message.id),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(message.id);
                    } else {
                      selected.remove(message.id);
                    }
                  }),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(selected),
              child: Text(l.complaintUseMessages),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) setState(() => _selected = result);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final provider = complaintReasonsProvider(language);
    final reasons = ref.watch(provider);
    final items = reasons.asData?.value ?? const <PublicComplaintReasonOut>[];
    final available = items.where((reason) => reason.id.isNotEmpty).toList();
    final canSend = available.any((reason) => reason.id == _reason);
    return PopScope(
      canPop: !_sending,
      child: FlowScaffold(
        title: l.complaintAction,
        footer: [
          FilledButton(
            onPressed: canSend && !_sending
                ? () => unawaited(_send(available, language))
                : null,
            child: Text(_sending ? l.complaintSending : l.complaintSend),
          ),
        ],
        children: [
          Text(complaintTargetLabel(l, widget.type)),
          switch (reasons) {
            AsyncError(:final error) => ApiErrorView(
              error: error,
              onRetry: () => ref.invalidate(provider),
            ),
            AsyncLoading() => const Center(child: CircularProgressIndicator()),
            _ when available.isEmpty => InlineNotice(
              message: l.complaintNoReasons,
              action: TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(l.errorRetry),
              ),
            ),
            _ => FormSection(
              title: l.complaintReason,
              child: RadioGroup<String>(
                groupValue: _reason,
                onChanged: (value) => setState(() => _reason = value),
                child: Column(
                  children: [
                    for (final reason in available)
                      RadioListTile<String>(
                        value: reason.id,
                        enabled: !_sending,
                        contentPadding: EdgeInsets.zero,
                        title: Text(reason.name),
                        subtitle: Text(l.complaintRule(reason.rulesClause)),
                      ),
                  ],
                ),
              ),
            ),
          },
          if (widget.message case final message?)
            FormSection(
              title: l.complaintAttachments,
              description: l.complaintAttachmentsHint,
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.attach_file),
                    title: _MessagePreview(message),
                    subtitle: Text(l.complaintReportedMessage),
                  ),
                  for (final candidate in widget.otherMessages)
                    if (_selected.contains(candidate.id))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.attach_file),
                        title: _MessagePreview(candidate),
                      ),
                  if (widget.otherMessages.isNotEmpty)
                    TextButton(
                      onPressed: _sending ? null : _chooseMessages,
                      child: Text(l.complaintChooseMessages),
                    ),
                ],
              ),
            ),
          TextField(
            controller: _comment,
            enabled: !_sending,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(labelText: l.complaintComment),
          ),
          if (_error case final error?)
            InlineNotice(
              message: complaintFailureMessage(l, error),
              tone: NoticeTone.error,
            ),
        ],
      ),
    );
  }
}

class _MessagePreview extends StatelessWidget {
  const _MessagePreview(this.message);

  final ComplaintMessagePreview message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(message.sentAt, style: Theme.of(context).textTheme.bodySmall),
      if (message.text.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: CampusSpace.xs),
          child: Text(message.text),
        ),
      if (message.photoCount > 0)
        Text(context.l10n.complaintPhotoCount(message.photoCount)),
    ],
  );
}
