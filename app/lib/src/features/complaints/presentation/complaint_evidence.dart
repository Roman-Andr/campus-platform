import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';

/// The visible text and metadata at the time the report was opened.
typedef ComplaintMessagePreview = ({
  String id,
  String text,
  String sentAt,
  int photoCount,
});

class ComplaintEvidence extends StatelessWidget {
  const ComplaintEvidence({
    required this.reported,
    required this.selected,
    this.action,
    super.key,
  });

  final ComplaintMessagePreview reported;
  final List<ComplaintMessagePreview> selected;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FormSection(
      title: l.complaintAttachments,
      description: l.complaintAttachmentsHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: CampusSpace.xs,
        children: [
          Semantics(
            liveRegion: true,
            child: StatusLabel(
              data: StatusViewData(
                label: l.complaintEvidenceCount(selected.length + 1),
              ),
            ),
          ),
          _EvidenceRow(message: reported, note: l.complaintReportedMessage),
          for (final message in selected) _EvidenceRow(message: message),
          ?action,
        ],
      ),
    );
  }
}

class _EvidenceRow extends StatelessWidget {
  const _EvidenceRow({required this.message, this.note});

  final ComplaintMessagePreview message;
  final String? note;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const ExcludeSemantics(child: Icon(Icons.attach_file)),
    title: ComplaintMessageExcerpt(message),
    subtitle: note == null ? null : Text(note!),
  );
}

class ComplaintMessageExcerpt extends StatelessWidget {
  const ComplaintMessageExcerpt(this.message, {super.key});

  final ComplaintMessagePreview message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: CampusSpace.xs,
    children: [
      Text(message.sentAt, style: Theme.of(context).textTheme.bodySmall),
      if (message.text.isNotEmpty) Text(message.text),
      if (message.photoCount > 0)
        Text(context.l10n.complaintPhotoCount(message.photoCount)),
    ],
  );
}
