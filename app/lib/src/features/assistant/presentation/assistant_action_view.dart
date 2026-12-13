import 'dart:async';

import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../listings/presentation/components/food_time_left.dart';
import '../data/assistant_api.dart';
import 'assistant_gallery_view.dart';
import 'assistant_photo_view.dart';
import 'assistant_publication_view.dart';

class AssistantActionView extends StatefulWidget {
  const AssistantActionView({
    required this.card,
    this.error,
    this.onConfirm,
    this.onEdit,
    this.onOpenDraft,
    this.onReject,
    this.onRefresh,
    this.onSelectGallery,
    this.gallerySession,
    super.key,
  });

  final AssistantActionCard card;
  final String? error;
  final VoidCallback? onConfirm;
  final VoidCallback? onEdit;
  final VoidCallback? onOpenDraft;
  final VoidCallback? onReject;
  final VoidCallback? onRefresh;
  final ValueChanged<List<String>>? onSelectGallery;
  final CancelToken? gallerySession;

  @override
  State<AssistantActionView> createState() => _AssistantActionViewState();
}

class _AssistantActionViewState extends State<AssistantActionView> {
  Timer? _timer;
  bool _elapsed = false;
  String? _loadedPhoto;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(AssistantActionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.expiresAt != widget.card.expiresAt ||
        oldWidget.card.state != widget.card.state) {
      _scheduleExpiry();
    }
  }

  void _scheduleExpiry() {
    _timer?.cancel();
    final remaining = widget.card.expiresAt.difference(DateTime.now());
    _elapsed = remaining <= Duration.zero;
    if (!_elapsed && widget.card.state == ActionState.proposed) {
      _timer = Timer(remaining, () => setState(() => _elapsed = true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final card = widget.card;
    final giveawayDraft =
        card.operation == assistantGiveawayPhotoDraftOperation;
    final attachment =
        giveawayDraft || card.operation == 'attach_assistant_photo';
    final listingEdit = card.operation == 'edit_own_listing_text';
    final state = _elapsed && card.state == ActionState.proposed
        ? ActionState.expired
        : card.state;
    final status = switch (state) {
      ActionState.proposed => null,
      ActionState.confirmed when attachment => l10n.assistantPhotoAttaching,
      ActionState.confirmed => l10n.assistantActionConfirmed,
      ActionState.executed => l10n.assistantActionExecuted,
      ActionState.failed => l10n.assistantActionFailed,
      ActionState.rejected => l10n.assistantActionRejected,
      ActionState.expired => l10n.assistantActionExpired,
      _ => null,
    };
    final data = card.parameters;
    final listingPreview = card.listingPreview;
    final galleryAction = card.operation == 'edit_own_listing_gallery';
    final targetId = Uri.encodeComponent(card.targetId);
    final path = switch (card.operation) {
      'draft_message' => '/users/$targetId',
      'cancel_resource_booking' => AppRoutes.myResourceBookings,
      'book_resource_slot' => AppRoutes.resourceOf(
        card.targetId,
        at: DateTime.tryParse(data.startsAt ?? ''),
      ),
      _ => '/listings/$targetId',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CampusSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.xs,
          children: [
            Text(card.label, style: Theme.of(context).textTheme.titleMedium),
            if (listingPreview != null)
              AssistantPublicationView(listingPreview),
            if (giveawayDraft) Text(card.targetLabel),
            if (giveawayDraft && state == ActionState.executed)
              TextButton(
                onPressed: widget.onOpenDraft,
                child: Text(l10n.assistantPhotoOpenPrivateDraft),
              ),
            if (!giveawayDraft &&
                (listingPreview == null || state == ActionState.executed))
              TextButton(
                onPressed: () => context.push(path),
                child: Text(
                  listingPreview == null
                      ? card.targetLabel
                      : l10n.assistantOpenListing,
                ),
              ),
            if (data.foodExpiresAt case final deadline?) FoodTimeLeft(deadline),
            if (data.slotCount case final count?)
              Text(l10n.bookingSlotCount(count)),
            if (data.units case final units?)
              Text(l10n.assistantActionUnits(units)),
            if (data.joinQueue case final joinQueue?)
              Text(
                joinQueue
                    ? l10n.assistantActionJoinQueue
                    : l10n.assistantActionSkipQueue,
              ),
            if ((data.startsAt, data.timezone) case (final start?, final zone?))
              Text(l10n.assistantActionStart(start, zone)),
            if (data.interactionId case final interaction?)
              SelectableText(l10n.assistantActionInteraction(interaction)),
            if (data.text case final draftText? when listingPreview == null)
              SelectableText(draftText),
            if (data.photoId case final id?)
              AssistantPhotoView(
                key: ValueKey(id),
                id: id,
                onReady: () => setState(() => _loadedPhoto = id),
              ),
            if (data.listingEdit case final preview?)
              _ListingEditDiff(preview: preview),
            Text(card.consequence),
            if (state == ActionState.proposed && data.gallery != null)
              AssistantGalleryView(
                listingId: card.targetId,
                preview: data.gallery!,
                onSelect: widget.onSelectGallery,
                session: widget.gallerySession,
                onConfirm: widget.onConfirm,
              ),
            if (status != null) Text(status),
            if (attachment && state == ActionState.confirmed)
              TextButton(
                onPressed: widget.onRefresh,
                child: Text(l10n.assistantPhotoCheckStatus),
              ),
            if (widget.error ?? card.failureText case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (card.chatId case final chatId?)
              TextButton(
                onPressed: () =>
                    context.push('/chats/${Uri.encodeComponent(chatId)}'),
                child: Text(l10n.assistantActionOpenChat),
              ),
            if (state == ActionState.proposed)
              Wrap(
                spacing: CampusSpace.xs,
                children: [
                  if (!galleryAction)
                    FilledButton(
                      onPressed:
                          (listingEdit && data.listingEdit == null) ||
                              (attachment &&
                                  (_loadedPhoto == null ||
                                      _loadedPhoto != data.photoId))
                          ? null
                          : widget.onConfirm,
                      child: Text(switch (card.operation) {
                        assistantGiveawayPhotoDraftOperation =>
                          l10n.assistantPhotoCreatePrivateDraft,
                        'draft_message' => l10n.assistantActionSendDraft,
                        'edit_own_listing_text' =>
                          l10n.assistantListingEditApply,
                        _ when listingPreview != null =>
                          l10n.assistantPublishListing,
                        _ => l10n.assistantActionConfirm,
                      }),
                    ),
                  if (!galleryAction && !giveawayDraft)
                    TextButton(
                      onPressed: widget.onEdit,
                      child: Text(l10n.assistantActionEdit),
                    ),
                  TextButton(
                    onPressed: widget.onReject,
                    child: Text(l10n.consentCancel),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _ListingEditDiff extends StatelessWidget {
  const _ListingEditDiff({required this.preview});

  final AssistantListingEditPreview preview;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context).textTheme;
    final before = preview.before;
    final after = preview.after;

    List<Widget> field(String label, String oldText, String newText) => [
      Text(label, style: theme.titleSmall),
      Text(l10n.assistantListingEditBefore, style: theme.labelMedium),
      SelectableText(oldText),
      Text(l10n.assistantListingEditAfter, style: theme.labelMedium),
      SelectableText(newText),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        if (before.title != after.title)
          ...field(l10n.assistantListingEditTitle, before.title, after.title),
        if (before.description != after.description)
          ...field(
            l10n.assistantListingEditDescription,
            before.description,
            after.description,
          ),
      ],
    );
  }
}

class AssistantNoticeView extends StatelessWidget {
  const AssistantNoticeView({required this.notice, this.onChoice, super.key});

  final ActionNotice notice;
  final ValueChanged<AssistantOption>? onChoice;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(notice.text),
      if (notice.path case final path?)
        TextButton(
          onPressed: () => context.push(path),
          child: Text(context.l10n.assistantActionOpenScreen),
        ),
      for (final option in notice.options ?? const <AssistantOption>[])
        OutlinedButton(
          onPressed: onChoice == null ? null : () => onChoice!(option),
          child: Text(option.title),
        ),
    ],
  );
}
