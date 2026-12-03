import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';

class AppealStatusCard extends StatelessWidget {
  const AppealStatusCard({
    required this.title,
    required this.outcome,
    required this.filed,
    this.reviewDeadline,
    this.overdue = false,
    super.key,
  });

  final String title;
  final String? outcome;
  final String filed;
  final String? reviewDeadline;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final status = switch (outcome) {
      'upheld' => StatusViewData(
        label: l.appealUpheld,
        tone: NoticeTone.success,
      ),
      'dismissed' => StatusViewData(
        label: l.appealDismissed,
        tone: NoticeTone.error,
      ),
      null => StatusViewData(label: l.appealPending, tone: NoticeTone.warning),
      _ => StatusViewData(label: l.complaintStatusUnknown),
    };
    return FormSection(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: CampusSpace.sm,
        children: [
          Semantics(liveRegion: true, child: StatusLabel(data: status)),
          Text(filed),
          if (reviewDeadline case final deadline?)
            InlineNotice(
              message: overdue
                  ? l.appealOverdue(deadline)
                  : l.appealDeadline(deadline),
              tone: overdue ? NoticeTone.warning : NoticeTone.information,
              leadingIcon: Icons.schedule,
            ),
        ],
      ),
    );
  }
}

class AppealUnavailableNotice extends StatelessWidget {
  const AppealUnavailableNotice({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) =>
      InlineNotice(message: message, tone: NoticeTone.warning);
}
