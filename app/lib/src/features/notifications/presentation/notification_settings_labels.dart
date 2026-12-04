import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';

String notificationTypeLabel(AppLocalizations l10n, String type) =>
    switch (type) {
      'page.published' => l10n.notificationTypePagePublication,
      'forum.topic_reply' => l10n.forumTopicReplyNotification,
      'forum.comment_reply' => l10n.forumCommentReplyNotification,
      'listing.saved_search' => l10n.notificationTypeSavedSearch,
      'reputation.badge_awarded' => l10n.notificationTypeBadgeAwarded,
      'listing.activity' => l10n.notificationTypeListingActivity,
      'listing.cancelled' => l10n.notificationTypeListingCancelled,
      'listing.waitlist_joined' => l10n.notificationTypeWaitlistJoined,
      'listing.waitlist_cleared' => l10n.notificationTypeWaitlistCleared,
      'listing.waitlist_open' => l10n.notificationTypeWaitlistOpen,
      'listing.offer' => l10n.notificationTypeOffer,
      'listing.offer_expired' => l10n.notificationTypeOfferExpired,
      'listing.purchase.conditions_changed' =>
        l10n.notificationTypePurchaseConditions,
      'listing.purchase.fixed' => l10n.notificationTypePurchaseFixed,
      'listing.purchase.cancelled' => l10n.notificationTypePurchaseCancelled,
      'listing.purchase.reminder' => l10n.notificationTypePurchaseReminder,
      'listing.purchase.withdrawal_requested' =>
        l10n.notificationTypeWithdrawalRequested,
      'listing.purchase.withdrawal_decided' =>
        l10n.notificationTypeWithdrawalDecided,
      'listing.purchase.payment' => l10n.notificationTypePurchasePayment,
      'listing.meeting.proposed' => l10n.notificationTypeMeetingProposed,
      'listing.meeting.scheduled' => l10n.notificationTypeMeetingScheduled,
      'listing.meeting.rescheduled' => l10n.notificationTypeMeetingRescheduled,
      'listing.meeting.reminder' => l10n.notificationTypeMeetingReminder,
      'response.created' => l10n.notificationTypeResponse,
      'booking.changed' => l10n.notificationTypeBooking,
      'booking.offer' => l10n.bookingOfferNotification,
      'booking.reminder' => l10n.bookingReminderNotification,
      'status.changed' => l10n.notificationTypeStatus,
      'message.received' => l10n.notificationTypeMessage,
      'deadline.reminder' => l10n.notificationTypeDeadline,
      'moderation.decided' => l10n.notificationTypeModeration,
      'event.reminder' => l10n.notificationTypeEvent,
      'return.reminder' => l10n.notificationTypeReturn,
      _ => l10n.notificationTypeOther(type),
    };

String notificationSettingsFailure(AppLocalizations l10n, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(code: ProblemCode.notificationSettingsVersionConflict) =>
        l10n.notificationSettingsConflict,
      ProblemFailure(code: ProblemCode.notificationQuietHoursInvalid) =>
        l10n.notificationSettingsEqualTimes,
      ProblemFailure(code: ProblemCode.notificationChatForbidden) =>
        l10n.notificationSettingsChatForbidden,
      ProblemFailure(code: ProblemCode.notificationTypeUnknown) =>
        l10n.notificationSettingsTypeUnavailable,
      _ => apiFailureMessage(l10n, error),
    };
