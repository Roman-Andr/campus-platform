import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../listings/application/listings.dart';
import '../../listings/domain/no_show.dart';
import '../../listings/presentation/status_labels.dart';
import '../application/disputes.dart';
import 'dispute_attachments.dart';
import 'dispute_labels.dart';
import 'dispute_subject_card.dart';

class DisputeScreen extends ConsumerStatefulWidget {
  const DisputeScreen({required this.id, this.opened, super.key});

  final String id;
  final DisputeDetailOut? opened;

  @override
  ConsumerState<DisputeScreen> createState() => _DisputeScreenState();
}

class _DisputeScreenState extends ConsumerState<DisputeScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final provider = disputeProvider(widget.id);
    final current = ref.read(provider).value;
    if (current != null) ref.invalidate(listingProvider(current.listingId));
    ref.invalidate(provider);
    try {
      await ref.read(provider.future);
    } on Object {
      // The provider exposes the failure and the retry action.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = ref.watch(disputeProvider(widget.id));
    ref.listen(networkStatusProvider, (previous, current) {
      if (previous == false && current) unawaited(_refresh());
    });
    final failure = result.error;
    final opened = widget.opened?.id == widget.id ? widget.opened : null;
    final detail = failure == null
        ? result.value ?? opened
        : ApiFailure.from(failure) is NetworkFailure
        ? result.value ?? opened
        : null;
    final listing = detail == null
        ? null
        : ref.watch(listingProvider(detail.listingId));
    final String Function(DateTime) cityTime = switch (listing?.value) {
      final value? => noShowCityTime(value, l),
      _ => (DateTime date) => formatCityTime(
        date,
        timezone: 'Etc/UTC',
        city: 'UTC',
        l10n: l,
        includeDate: true,
        alwaysShowZone: true,
      ),
    };
    final decided = detail?.status == DisputeStatus.resolved;
    return FlowScaffold(
      title: decided ? l.disputeDecisionTitle : l.disputeTitle,
      titleInAppBar: true,
      contentPadding: CampusSpace.page,
      onRefresh: _refresh,
      appBarActions: [
        IconButton(
          onPressed: result.isLoading ? null : _refresh,
          icon: const Icon(Icons.refresh),
          tooltip: l.noShowRefresh,
        ),
      ],
      children: [
        if (failure != null)
          InlineNotice(
            message: disputeFailureMessage(l, failure, cityTime: cityTime),
            tone: NoticeTone.error,
            action: TextButton(onPressed: _refresh, child: Text(l.errorRetry)),
          ),
        if (detail == null && failure == null)
          const Center(child: CircularProgressIndicator()),
        if (detail != null) ...[
          _StatusCard(status: detail.status),
          if (decided)
            _Section(
              title: l.disputeTimeline,
              child: _DecisionSummary(detail: detail, cityTime: cityTime),
            ),
          if (decided)
            TextButton(
              onPressed: () => context.push(
                AppRoutes.appealsFor(
                  AppealTarget.disputeResolution,
                  objectId: detail.id,
                ),
              ),
              child: Text(l.appealsTitle),
            ),
          if (listing?.value case final subject?)
            DisputeSubjectCard(
              listing: subject,
              subject: disputeKindLabel(l, detail.kind),
              onTap: () => context.push(
                '/listings/${Uri.encodeComponent(detail.listingId)}',
              ),
            )
          else if (listing?.isLoading ?? false)
            const LinearProgressIndicator()
          else
            InlineNotice(message: l.disputeListingUnavailable),
          if (detail.statement case final statement?
              when statement.trim().isNotEmpty)
            _Section(title: l.disputeReason, child: Text(statement)),
          if (result.asData?.value.attachmentFileIds case final files?
              when files.isNotEmpty)
            _Section(
              title: l.disputeAttachments,
              child: DisputeAttachments(disputeId: detail.id, fileIds: files),
            ),
          _Section(
            title: decided ? l.disputeEarlierEvents : l.disputeTimeline,
            child: _Chronology(detail: detail, cityTime: cityTime),
          ),
          if (detail.marks.isNotEmpty)
            _Section(
              title: l.noShowMarksTitle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final mark in detail.marks)
                    Text(disputeMarkStatusLabel(l, mark.status)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status});

  final DisputeStatus status;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final semantic = CampusColors.of(context);
    final inReview = status == DisputeStatus.open;
    final decided = status == DisputeStatus.resolved;
    final foreground = inReview ? semantic.onWarning : colors.onSurface;
    final background = inReview ? semantic.warning : colors.secondaryContainer;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(
                colors.surface.withValues(alpha: 0.2),
                background,
              ),
              background,
            ],
          ),
        ),
        child: Padding(
          padding: CampusSpace.page,
          child: Row(
            spacing: CampusSpace.md,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  inReview
                      ? Icons.schedule
                      : decided
                      ? Icons.check_circle_outline
                      : Icons.info_outline,
                  color: foreground,
                  size: CampusSpace.xl,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CampusSpace.xs,
                  children: [
                    Text(
                      disputeStatusLabel(l, status),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: foreground,
                      ),
                    ),
                    if (inReview || decided)
                      Text(
                        inReview
                            ? l.disputeUnderReviewDetail
                            : l.disputeDecidedDetail,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: foreground,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: CampusSpace.xs,
    children: [
      SectionHeading(title: title),
      child,
    ],
  );
}

class _DecisionSummary extends StatelessWidget {
  const _DecisionSummary({required this.detail, required this.cityTime});

  final DisputeDetailOut detail;
  final String Function(DateTime) cityTime;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final action = detail.action.toJson() as String?;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: CampusSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: CampusSpace.sm,
          children: [
            Text(
              disputeActionLabel(l, action),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (detail.resolution case final reason?
                when reason.trim().isNotEmpty && action != 'late_qr')
              Text(reason),
            if (detail.resolvedAt case final at?)
              Text(cityTime(at), style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _Chronology extends StatelessWidget {
  const _Chronology({required this.detail, required this.cityTime});

  final DisputeDetailOut detail;
  final String Function(DateTime) cityTime;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final rows = <(DateTime, String, String?)>[
      for (final event in detail.history)
        if (!(event.details?['dispute_id'] == detail.id &&
            const {
              'dispute_opened',
              'dispute_resolved',
              'no_show_disputed',
              'event_no_show_disputed',
            }.contains(event.action)))
          (
            event.createdAt,
            _eventLabel(l, event),
            event.reason == 'loan_not_returned'
                ? null
                : interactionReasonLabel(l, event.reason),
          ),
      (detail.openedAt, l.disputeOpened, null),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final pending = detail.status == DisputeStatus.open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (at, title, reason)) in rows.indexed)
          _ChronologyRow(
            title: title,
            time: cityTime(at),
            reason: reason,
            linked: index < rows.length - 1 || pending,
          ),
        if (pending)
          _ChronologyRow(
            title: l.disputeDecisionTitle,
            time: l.disputeDecisionPending,
            pending: true,
          ),
      ],
    );
  }

  String _eventLabel(AppLocalizations l, DisputeEventOut event) =>
      switch (event.action) {
        'loan_not_returned' => l.timelineLoanNotReturned,
        'loan_handed_over' => l.timelineLoanHandedOver,
        'loan_returned' => l.timelineLoanReturned,
        'no_show_marked' ||
        'no_show_automatic' ||
        'event_no_show_vote' => l.disputeNoShow,
        'payment_claimed' => l.disputePayment,
        'requested' => l.timelineRequested,
        'meeting_proposed' => l.timelineMeetingProposed,
        'meeting_scheduled' => l.timelineMeetingScheduled,
        'meeting_rescheduled' => l.timelineMeetingRescheduled,
        'transition' => l.timelineTransition,
        _ => l.timelineOther,
      };
}

class _ChronologyRow extends StatelessWidget {
  const _ChronologyRow({
    required this.title,
    required this.time,
    this.reason,
    this.linked = false,
    this.pending = false,
  });

  final String title;
  final String time;
  final String? reason;
  final bool linked;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = pending ? colors.outline : colors.primary;
    return Stack(
      children: [
        if (linked)
          PositionedDirectional(
            start: CampusSpace.sm - 1,
            top: CampusSpace.md,
            bottom: 0,
            child: Container(width: 2, color: colors.outlineVariant),
          ),
        Padding(
          padding: const EdgeInsets.only(
            top: CampusSpace.xs,
            bottom: CampusSpace.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CampusSpace.md,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: CampusSpace.xs),
                child: ExcludeSemantics(
                  child: Icon(
                    pending
                        ? Icons.radio_button_unchecked
                        : Icons.radio_button_checked,
                    size: CampusSpace.md,
                    color: accent,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(time, style: theme.textTheme.bodySmall),
                    if (reason case final text? when text.trim().isNotEmpty)
                      Text(text),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
