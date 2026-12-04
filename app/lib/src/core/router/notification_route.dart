import '../../features/forum/forum_screens.dart' show forumTopicPath;
import '../api/api_client.dart' show AppealTarget;
import 'app_router.dart';

/// The screen a notification opens, or null when the client has none for it.
///
/// The server puts the object into `params` of the notification payload; the
/// client only maps the known types, so a new type never opens a wrong screen.
String? notificationRoute(String type, Map<String, Object?> data) {
  if (type == 'campus.weekly_digest') {
    final id = data['digest_id'];
    return id is String && notificationLinkId(id) != null
        ? AppRoutes.weeklyDigestOf(id)
        : null;
  }
  if (type == 'page.published') {
    final id = data['page_id'];
    return id is String && id.isNotEmpty ? AppRoutes.communityPageOf(id) : null;
  }
  if (type == 'forum.topic_reply' || type == 'forum.comment_reply') {
    final id = data['topic_id'];
    return id is String && id.isNotEmpty ? forumTopicPath(id) : null;
  }
  if (type == 'listing.saved_search') {
    final id = data['saved_search_id'];
    return id is String && id.isNotEmpty ? AppRoutes.savedSearchOf(id) : null;
  }
  if (type == 'reputation.badge_awarded') return AppRoutes.profile;
  if (type == 'message.received') {
    final chatId = data['chat_id'];
    if (chatId is! String || chatId.isEmpty) return null;
    final sequence = data['message_sequence'];
    return AppRoutes.chatOf(
      chatId,
      messageSequence: sequence is int && sequence > 0 ? sequence : null,
    );
  }
  if (data['appeal_id'] case final String id
      when type == 'moderation.decided' && id.isNotEmpty) {
    return AppRoutes.appealOf(id);
  }
  if (data['decision_id'] case final String id
      when id.isNotEmpty &&
          (type == 'moderation.decided' || type == 'moderation.hidden')) {
    return AppRoutes.appealsDecisionOf(id);
  }
  if (data['case_id'] case final String id
      when type == 'moderation.hidden' &&
          data['hidden'] == true &&
          id.isNotEmpty) {
    return AppRoutes.appealsFor(AppealTarget.contentHide, caseId: id);
  }
  if (data['dispute_id'] case final String id
      when type == 'moderation.decided' && id.isNotEmpty) {
    return AppRoutes.disputeOf(id);
  }
  if (type == 'booking.reminder') return AppRoutes.myResourceBookings;
  if (type == 'booking.offer' || type == 'booking.changed') {
    if (data['resource_id'] case final String id when id.isNotEmpty) {
      final time = data['time'];
      return AppRoutes.resourceOf(
        id,
        at: time is String ? DateTime.tryParse(time) : null,
      );
    }
  }
  final listingId = data['listing_id'];
  if (listingId is! String || listingId.isEmpty) return null;
  final listing = '/listings/${Uri.encodeComponent(listingId)}';
  final entryId = data['entry_id'];
  final revision = data['offer_revision'];
  final expires = data['offer_expires_at'];
  final interactionId = data['interaction_id'];
  final interaction = interactionId is String && interactionId.isNotEmpty
      ? '$listing/interactions/${Uri.encodeComponent(interactionId)}'
      : null;
  return switch (type) {
    'listing.offer' => AppRoutes.placeOfferOf(
      listingId,
      entryId: entryId is String && entryId.isNotEmpty ? entryId : null,
      revision: revision is String && revision.isNotEmpty ? revision : null,
      expiresAt: revision is! String && expires is String
          ? DateTime.tryParse(expires)
          : null,
    ),
    'listing.activity' ||
    'listing.cancelled' ||
    'listing.purchase.payment' => interaction ?? listing,
    'listing.meeting.proposed' ||
    'listing.meeting.scheduled' ||
    'listing.meeting.rescheduled' ||
    'listing.meeting.reminder' =>
      interaction == null ? listing : '$interaction/meeting',
    'listing.offer_expired' ||
    'listing.waitlist_joined' ||
    'listing.waitlist_open' ||
    'listing.waitlist_cleared' ||
    'listing.purchase.conditions_changed' ||
    'listing.purchase.fixed' ||
    'listing.purchase.cancelled' ||
    'listing.purchase.reminder' ||
    'listing.purchase.withdrawal_requested' ||
    'listing.purchase.withdrawal_decided' => listing,
    _ => null,
  };
}

final _notificationId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String? notificationLinkId(String? value) =>
    value != null && _notificationId.hasMatch(value) ? value : null;

/// Telegram launch parameters only select an inbox item. The authenticated
/// API checks ownership before the app receives a route to the object.
String? telegramNotificationLocation(String? startParameter) {
  if (startParameter == null || !startParameter.startsWith('n_')) return null;
  final id = notificationLinkId(startParameter.substring(2));
  return id == null ? null : '${AppRoutes.notifications}?open=$id';
}
