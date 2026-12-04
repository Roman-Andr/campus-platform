import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/generated/campus_api.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../application/chat_access.dart';
import '../domain/chat.dart';

/// A message for a failed chat request, with texts from the localization.
///
/// Chat-specific Problem Details explain the rules of the module (a dialog
/// that is not available, an alumni creating a new one, a conflicting client
/// UUID); everything else falls back to the shared API messages.
String chatFailureMessage(
  AppLocalizations l10n,
  Object error, {
  bool alumni = false,
}) {
  if (error is ChatAccessLost) return l10n.chatNotFound;
  final failure = ApiFailure.from(error);
  if (failure is ProblemFailure) {
    return switch (failure.code) {
      ProblemCodeKnown(value: ProblemCodeValue.chatNotFound) =>
        l10n.chatNotFound,
      ProblemCodeKnown(value: ProblemCodeValue.chatForbidden) =>
        alumni ? l10n.chatForbiddenAlumni : l10n.chatUnavailable,
      ProblemCodeKnown(value: ProblemCodeValue.chatMessageConflict) =>
        l10n.chatFailureConflict,
      ProblemCodeKnown(value: ProblemCodeValue.chatMessageInvalid) =>
        l10n.chatFailureInvalid,
      ProblemCodeKnown(value: ProblemCodeValue.chatRateLimited) =>
        l10n.chatFailureRateLimited,
      ProblemCodeKnown(value: ProblemCodeValue.chatLinkInvalid) =>
        l10n.chatFailureInvalid,
      ProblemCodeKnown(value: ProblemCodeValue.chatSelf) =>
        l10n.chatFailureInvalid,
      ProblemCodeKnown(value: ProblemCodeValue.chatMessageDeleted) =>
        l10n.chatMessageDeleted,
      ProblemCodeKnown(value: ProblemCodeValue.chatPhotoInvalid) =>
        l10n.chatPhotoInvalid,
      ProblemCodeKnown(value: ProblemCodeValue.chatPhotoExpired) =>
        l10n.chatPhotoExpired,
      _ when failure.status == 403 => l10n.chatActionForbidden,
      _ when failure.status == 404 => l10n.chatMessageUnavailable,
      _ => apiFailureMessage(l10n, error),
    };
  }
  return apiFailureMessage(l10n, error);
}

/// A message for a failed chat search.
String chatSearchFailureMessage(AppLocalizations l10n, Object error) {
  final failure = ApiFailure.from(error);
  if (failure is NetworkFailure) return l10n.chatSearchNetwork;
  if (failure is ProblemFailure &&
      failure.code == ProblemCode.chatSearchInvalid) {
    return l10n.chatSearchTooLong;
  }
  return l10n.chatSearchFailed;
}

/// A message for an outbox row that has not been delivered.
String outgoingFailureMessage(
  AppLocalizations l10n,
  OutgoingChatFailure? failure,
) => switch (failure) {
  null => l10n.chatMessageWaiting,
  OutgoingChatFailure.network => l10n.chatFailureNetwork,
  OutgoingChatFailure.rateLimited => l10n.chatFailureRateLimited,
  OutgoingChatFailure.forbidden => l10n.chatFailureForbidden,
  OutgoingChatFailure.notFound => l10n.chatNotFound,
  OutgoingChatFailure.conflict => l10n.chatFailureConflict,
  OutgoingChatFailure.invalid => l10n.chatFailureInvalid,
  OutgoingChatFailure.unauthorized => l10n.chatFailureUnauthorized,
  OutgoingChatFailure.server => l10n.chatFailureServer,
  OutgoingChatFailure.photo => l10n.chatPhotoInvalid,
  OutgoingChatFailure.unexpected => l10n.chatFailureUnexpected,
};

/// A group uses its listing title, while a personal chat uses its peer.
String chatDisplayName(AppLocalizations l10n, ChatOutput chat, String? myId) {
  if (chatGroupLabel(l10n, chat.kind) case final groupLabel?) {
    final title = chat.listingTitle?.trim();
    if (title != null && title.isNotEmpty) return title;
    return groupLabel;
  }
  final other = otherParticipant(chat, myId);
  final name = other == null ? null : participantName(other);
  return name == null || name.isEmpty ? l10n.chatsUnnamed : name;
}

String? chatGroupLabel(AppLocalizations l10n, String kind) => switch (kind) {
  'event' => l10n.chatEventGroup,
  'ride' => l10n.chatRideGroup,
  'purchase' => l10n.chatPurchaseGroup,
  _ => null,
};

IconData chatContextIcon(String? kind) => switch (kind) {
  'event' => Icons.event_outlined,
  'purchase' => Icons.shopping_bag_outlined,
  _ => Icons.article_outlined,
};

String? chatListingContext(ChatOutput chat, String displayName) {
  final title = chat.listingTitle?.trim();
  if (isGroupChat(chat) ||
      title == null ||
      title.isEmpty ||
      title == displayName) {
    return null;
  }
  return title;
}

/// The moment of a chat message in the city zone of the user (ТЗ #44).
String chatTime(DateTime instant, UserOutput? user, AppLocalizations l10n) {
  final timezone = user?.cityTimezone;
  if (timezone == null) {
    return DateFormat.Hm(l10n.localeName).format(instant.toLocal());
  }
  return formatCityTime(
    instant,
    timezone: timezone,
    city: timezone,
    l10n: l10n,
  );
}
