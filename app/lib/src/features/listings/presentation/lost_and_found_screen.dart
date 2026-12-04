import 'dart:convert';

import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../profile/application/my_profile.dart';
import '../application/listings.dart';
import '../domain/help.dart';
import '../domain/lost_and_found.dart';
import 'cancellation.dart';
import 'components/service_listing_layout.dart';
import 'listing_photos.dart';
import 'listing_share_button.dart';
import 'listings_screens.dart';
import 'my_screens.dart';
import 'view_data/listing_status_data.dart';

class LostAndFoundScreen extends ConsumerWidget {
  const LostAndFoundScreen({
    required this.listing,
    required this.notice,
    required this.fresh,
    this.loadError,
    super.key,
  });

  final ListingOutput listing;
  final LostAndFoundOutput notice;
  final bool fresh;
  final Object? loadError;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final owner = user?.id == listing.authorId;
    final online = ref.watch(networkStatusProvider);
    final participation = user != null && !owner
        ? ref.watch(listingParticipationProvider(listing.id))
        : null;
    final mine = participation?.value ?? const <InteractionOutput>[];
    final canApply =
        user?.accountType == UserOutputAccountType.student ||
        (user?.accountType == UserOutputAccountType.employee &&
            listing.audience == Audience.community);
    final canRespond =
        fresh &&
        online &&
        canApply &&
        participation?.hasValue == true &&
        participation?.isLoading == false &&
        participation?.hasError == false &&
        helpCanRespond(listing, user?.id, mine);
    final document = notice.category == LostAndFoundCategory.document;
    final title = listingDisplayTitle(l, listing);

    Future<void> refresh() async {
      refreshListings(ref);
      try {
        await ref.read(listingProvider(listing.id).future);
      } on Object {
        // The listing provider exposes the failure on this screen.
      }
    }

    return ListingDetailPage(
      clubPageId: listing.clubPageId,
      title: title,
      translationListing: document ? null : listing,
      onRefresh: refresh,
      appBarActions: [
        if (fresh && ListingShareButton.available(listing))
          ListingShareButton(listing: listing),
        if (user != null && !owner && fresh)
          ReportContentButton(
            type: ComplaintTargetType.listing,
            id: listing.id,
            subject: title,
          ),
      ],
      labels: [
        StatusLabel(
          data: StatusViewData(
            label: lostAndFoundDirectionLabel(l, notice.direction),
          ),
        ),
        StatusLabel(data: listingStatusData(l, listing.status)),
      ],
      description: document ? notice.place ?? '' : listing.description,
      author: AuthorViewData(
        name: listing.authorName,
        redactedLabel: l.listingStatusUnknown,
      ),
      favorite: FavoriteButton(listing: listing),
      gallery: document
          ? const SizedBox.shrink()
          : ListingGallery(id: listing.id),
      summary: [
        if (notice.place case final String place when !document)
          Text('${l.lostFoundPlace} · $place'),
        if (DateTime.tryParse(notice.occurredOn) case final DateTime date
            when !document)
          Text(
            '${l.lostFoundDate} · ${DateFormat.yMMMd(l.localeName).format(date)}',
          ),
      ],
      details: [
        if (loadError case final error?)
          InlineNotice(
            message: lostAndFoundFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(onPressed: refresh, child: Text(l.errorRetry)),
          ),
        if (listing.hiddenReason case final reason?)
          InlineNotice(
            message: l.listingHiddenReason(reason),
            tone: NoticeTone.warning,
          ),
        if (participation?.isLoading == true && mine.isEmpty)
          const LinearProgressIndicator(),
        if (participation?.error case final error?)
          InlineNotice(
            message: lostAndFoundFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(onPressed: refresh, child: Text(l.errorRetry)),
          ),
        for (final item in mine)
          ListingDetailCard(
            key: ValueKey(item.id),
            children: [
              if (helpIsReserve(listing, item))
                StatusLabel(data: StatusViewData(label: l.lostFoundReserve)),
              if (item.claimDescription case final claim?) Text(claim),
              if (fresh &&
                  (item.status == InteractionStatus.pending ||
                      item.status == InteractionStatus.accepted))
                ListingChatButton(
                  recipientId: listing.authorId,
                  listingId: listing.id,
                  interactionId: item.id,
                ),
              ReservationTile(item: item, onListing: true, allowChanges: fresh),
            ],
          ),
        if (owner) ...[
          IncomingList(id: listing.id, allowChanges: fresh && online),
          if (fresh && listingCanBeCancelled(listing))
            CancelListingAction(item: listing),
          ListingOwnerActions(item: listing),
        ],
        if (canRespond)
          LostAndFoundResponseForm(
            listingId: listing.id,
            direction: notice.direction,
          ),
      ],
    );
  }
}

class LostAndFoundResponseForm extends ConsumerStatefulWidget {
  const LostAndFoundResponseForm({
    required this.listingId,
    required this.direction,
    super.key,
  });

  final String listingId;
  final LostAndFoundDirection direction;

  @override
  ConsumerState<LostAndFoundResponseForm> createState() =>
      _LostAndFoundResponseFormState();
}

class _LostAndFoundResponseFormState
    extends ConsumerState<LostAndFoundResponseForm> {
  final _claim = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _keys = MutationKeys();

  @override
  void dispose() {
    _claim.dispose();
    super.dispose();
  }

  Future<void> _respond() async {
    if (!_form.currentState!.validate()) throw const InvalidListingForm();
    final body = LostAndFoundResponseInput(
      description: widget.direction == LostAndFoundDirection.found
          ? _claim.text.trim()
          : null,
    );
    final intent = jsonEncode(body.toJson());
    await ref
        .read(campusApiProvider)
        .listings
        .respondToLostAndFound(
          listingId: widget.listingId,
          body: body,
          options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
        );
    _keys.done(intent);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Form(
      key: _form,
      child: ListingDetailCard(
        children: [
          if (widget.direction == LostAndFoundDirection.found) ...[
            TextFormField(
              key: const Key('lost-found-claim'),
              controller: _claim,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: l.lostFoundClaimDescription,
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? l.listingEditorCheckField
                  : null,
            ),
            Text(l.lostFoundClaimPrivacy),
          ],
          ListingAction(
            buttonKey: const Key('lost-found-respond'),
            label: lostAndFoundResponseLabel(l, widget.direction),
            run: _respond,
            failureMessage: lostAndFoundFailureMessage,
          ),
        ],
      ),
    );
  }
}
