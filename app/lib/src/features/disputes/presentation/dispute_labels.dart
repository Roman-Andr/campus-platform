import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../../points/domain/points.dart';

String disputeKindLabel(AppLocalizations l, DisputeKind kind) =>
    switch (kind.toJson()) {
      'no_show' => l.disputeNoShow,
      'not_returned' => l.disputeNotReturned,
      'payment' => l.disputePayment,
      'points' => l.disputePoints,
      _ => l.disputeTitle,
    };

String disputeStatusLabel(AppLocalizations l, DisputeStatus status) =>
    switch (status.toJson()) {
      'open' => l.disputeUnderReview,
      'resolved' => l.disputeDecided,
      _ => l.listingStatusUnknown,
    };

String disputeActionLabel(AppLocalizations l, String? action) =>
    switch (action) {
      'keep' => l.disputeDecisionKeep,
      'lift_no_show' => l.disputeDecisionLift,
      'complete' => l.listingCompleted,
      'confirm_payment' => l.disputeDecisionConfirmPayment,
      'reject_payment' => l.disputeDecisionRejectPayment,
      'reduce_points' => l.disputeDecisionReducePoints,
      'cancel_points' => l.disputeDecisionCancelPoints,
      'late_qr' => l.noShowLiftedAfterQr,
      _ => l.disputeDecided,
    };

List<String> pointsDecisionDetails(
  AppLocalizations l,
  Map<String, Object?>? details,
) {
  final requested = details?['requested_units'];
  final refunded = details?['refunded_units'];
  if (requested is! int || requested <= 0 || refunded is! int) return [];
  return [
    l.disputePointsRefunded(
      formatPoints(l, refunded / 2),
      formatPoints(l, requested / 2),
    ),
    if (details?['limit'] == 'points_balance_floor')
      l.disputePointsBalanceFloor,
    if (details?['limit'] == 'points_account_closed')
      l.disputePointsAccountClosed,
  ];
}

String disputeMarkStatusLabel(AppLocalizations l, String status) =>
    switch (status) {
      'counted' => l.noShowMarkCounted,
      'disputed' => l.noShowMarkDisputed,
      'removed' => l.noShowMarkRemoved,
      _ => l.listingStatusUnknown,
    };

String disputeFailureMessage(
  AppLocalizations l,
  Object error, {
  required String Function(DateTime) cityTime,
}) {
  final failure = ApiFailure.from(error);
  if (failure is! ProblemFailure) return apiFailureMessage(l, failure);
  return switch (failure.code.toJson()) {
    'dispute_closed' => l.disputeWindowClosed,
    'dispute_unavailable' => l.disputeUnavailable,
    'dispute_kind_invalid' => l.disputeWrongSubject,
    'dispute_forbidden' => l.disputeForbidden,
    'dispute_too_early' => switch (failure.problem.availableAt) {
      final at? => l.disputeAvailableAt(cityTime(at)),
      _ => l.disputeTooEarly,
    },
    'dispute_reason_invalid' => l.disputeReasonInvalid,
    'dispute_attachments_invalid' => l.disputeAttachmentsInvalid,
    'dispute_resolved' => l.disputeDecided,
    'dispute_state_conflict' => l.disputeUnavailable,
    'idempotency_key_reused' => l.disputeRequestChanged,
    _ when failure.status == 403 => l.disputeForbidden,
    _ => apiFailureMessage(l, failure),
  };
}
