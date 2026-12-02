import '../../../../core/api/api_client.dart';
import '../../application/waitlist.dart';

enum TaskDeadlineKind { meeting, returnLoan, reservation, response }

typedef TaskDeadline = ({TaskDeadlineKind kind, DateTime at});

bool isArchivedParticipation(ParticipationOutput item) => switch (item.status) {
  InteractionStatusKnown(
    value: InteractionStatusValue.completed ||
        InteractionStatusValue.noShow ||
        InteractionStatusValue.cancelled ||
        InteractionStatusValue.rejected,
  ) =>
    true,
  _ => false,
};

/// Only effective agreements and server deadlines affect presentation order.
TaskDeadline? taskDeadline(ParticipationOutput item, DateTime now) {
  final meeting = switch (item.meeting) {
    final MeetingOutput value => value,
    _ => null,
  };
  final candidates = [
    if (item.status == InteractionStatus.accepted) ...[
      (kind: TaskDeadlineKind.returnLoan, at: item.returnDueAt),
      (kind: TaskDeadlineKind.meeting, at: meeting?.scheduledAt),
      (kind: TaskDeadlineKind.reservation, at: item.reservationDueAt),
    ],
    if (item.status == InteractionStatus.pending)
      (kind: TaskDeadlineKind.response, at: item.responseDueAt),
  ];
  TaskDeadline? next;
  for (final candidate in candidates) {
    final at = candidate.at;
    if (at != null &&
        (at.isAfter(now) ||
            (candidate.kind == TaskDeadlineKind.returnLoan && item.overdue)) &&
        (next == null || at.isBefore(next.at))) {
      next = (kind: candidate.kind, at: at);
    }
  }
  return next;
}

List<({ParticipationOutput item, TaskDeadline? deadline})> orderedParticipation(
  Iterable<ParticipationOutput> items,
  DateTime now, {
  required bool archived,
}) {
  final rows = [
    for (final item in items)
      if (isArchivedParticipation(item) == archived)
        (item: item, deadline: taskDeadline(item, now)),
  ];
  // Sort by source index when priorities tie, including undated rows.
  final indexed = rows.indexed.toList()
    ..sort((a, b) {
      final first = a.$2.deadline?.at;
      final second = b.$2.deadline?.at;
      return switch ((first, second)) {
        (null, null) => a.$1.compareTo(b.$1),
        (null, _) => 1,
        (_, null) => -1,
        (final DateTime left, final DateTime right) =>
          left == right ? a.$1.compareTo(b.$1) : left.compareTo(right),
      };
    });
  return [for (final entry in indexed) entry.$2];
}

WaitlistEntryOutput? nextPlaceOffer(
  Iterable<WaitlistEntryOutput> entries,
  DateTime now,
) {
  WaitlistEntryOutput? next;
  for (final entry in entries) {
    if (offerRemaining(entry, now) > Duration.zero &&
        (next == null ||
            entry.offerExpiresAt!.isBefore(next.offerExpiresAt!))) {
      next = entry;
    }
  }
  return next;
}
