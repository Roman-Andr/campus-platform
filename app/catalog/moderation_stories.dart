import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/components/components.dart';
import 'package:campus/src/core/design_system/patterns/patterns.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/account_restriction/presentation/blocked_account_screen.dart';
import 'package:campus/src/features/appeals/presentation/appeal_status.dart';
import 'package:campus/src/features/complaints/presentation/complaint_evidence.dart';
import 'package:campus/src/features/complaints/presentation/complaints_screen.dart';
import 'package:campus/src/features/disputes/presentation/dispute_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:widgetbook/widgetbook.dart';

import 'story_support.dart';

final moderationStories = WidgetbookComponent(
  name: 'Moderation',
  useCases: [
    WidgetbookUseCase(
      name: 'Report evidence and submission',
      builder: (context) {
        final l = context.l10n;
        return StoryPage(
          children: [
            ComplaintEvidence(
              reported: (
                id: 'reported',
                text: fixture(
                  context,
                  'Send your student ID to claim the parcel.',
                  'Пришлите фото студенческого, чтобы забрать посылку.',
                ),
                sentAt: '18:27',
                photoCount: 1,
              ),
              selected: [
                (
                  id: 'selected',
                  text: fixture(
                    context,
                    'I received another request for my ID.',
                    'Мне снова прислали запрос на фото документа.',
                  ),
                  sentAt: '18:31',
                  photoCount: 0,
                ),
              ],
            ),
            InlineNotice(
              message: l.complaintSent(l.complaintStatusOpen),
              tone: NoticeTone.success,
            ),
            for (final status in [
              ComplaintStatus.open,
              ComplaintStatus.confirmed,
              ComplaintStatus.rejected,
            ])
              ComplaintStatusLabel(status: status),
            InlineNotice(message: l.complaintConflict, tone: NoticeTone.error),
          ],
        );
      },
    ),
    WidgetbookUseCase(
      name: 'Dispute and decision',
      builder: (context) {
        final l = context.l10n;
        return StoryPage(
          children: [
            const DisputeStatusNotice(status: DisputeStatus.open),
            FormSection(
              title: l.disputeTimeline,
              child: Column(
                children: [
                  TimelineEntry(
                    title: l.disputeOpened,
                    detail: '18:31',
                    icon: Icons.gavel_outlined,
                  ),
                  TimelineEntry(
                    title: l.disputeDecisionTitle,
                    detail: l.disputeDecisionPending,
                    icon: Icons.schedule,
                  ),
                ],
              ),
            ),
            const DisputeStatusNotice(status: DisputeStatus.resolved),
            FormSection(
              title: l.disputeDecisionOutcome,
              child: Text(l.disputeDecisionLift),
            ),
          ],
        );
      },
    ),
    WidgetbookUseCase(
      name: 'Appeal review and final outcomes',
      builder: (context) {
        final l = context.l10n;
        final filed = l.appealFiledAt('3.12.2026, 12:00 (UTC+3)');
        return StoryPage(
          children: [
            AppealStatusCard(
              title: l.appealContentHide,
              outcome: null,
              filed: filed,
              reviewDeadline: '6.12.2026, 12:00 (UTC+3)',
            ),
            for (final outcome in ['upheld', 'dismissed'])
              AppealStatusCard(
                title: l.disputeDecisionTitle,
                outcome: outcome,
                filed: filed,
              ),
            AppealUnavailableNotice(message: l.appealAlreadyFiled),
            AppealUnavailableNotice(message: l.appealUnavailable),
          ],
        );
      },
    ),
    WidgetbookUseCase(
      name: 'Hidden content and account restriction',
      builder: (context) {
        final l = context.l10n;
        return StoryPage(
          children: [
            FormSection(
              title: l.complaintsHidden,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ComplaintStatusLabel(status: ComplaintStatus.open),
                  Text(l.complaintRule('2.1')),
                  Text(l.complaintHiddenAt('3.12.2026, 12:00 (UTC+3)')),
                ],
              ),
            ),
            SectionHeading(title: l.accountBlockTitle),
            BlockedAccountFacts(
              reason: fixture(
                context,
                'Repeated posting of prohibited advertising.',
                'Повторная публикация запрещённой рекламы.',
              ),
              end: '10.12.2026, 12:00 (UTC+3)',
            ),
            InlineNotice(
              message: l.accountBlockSignInBody,
              leadingIcon: Icons.login,
              tone: NoticeTone.warning,
            ),
          ],
        );
      },
    ),
  ],
);
