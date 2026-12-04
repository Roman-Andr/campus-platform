import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../points/domain/points.dart';
import '../../profile/application/my_profile.dart';
import '../application/help_actions.dart';
import '../application/lesson_config.dart';
import '../application/listings.dart';
import '../domain/help.dart';
import '../domain/skills.dart';
import 'cancellation.dart';
import 'components/listing_trust.dart';
import 'components/service_listing_layout.dart';
import 'help_screen.dart';
import 'interaction_widgets.dart';
import 'lesson_widgets.dart';
import 'listing_photos.dart';
import 'listing_share_button.dart';
import 'listings_screens.dart';
import 'my_screens.dart';
import 'skill_screen.dart';
import 'view_data/listing_status_data.dart';

class ServiceListingScreen extends ConsumerStatefulWidget {
  const ServiceListingScreen({
    required this.listing,
    required this.refreshing,
    this.loadError,
    super.key,
  });

  final ListingOutput listing;
  final Object? loadError;
  final bool refreshing;

  @override
  ConsumerState<ServiceListingScreen> createState() =>
      _ServiceListingScreenState();
}

class _ServiceListingScreenState extends ConsumerState<ServiceListingScreen> {
  final _incomingKey = GlobalKey();
  bool _responding = false;
  Object? _responseError;

  Future<void> _respond() async {
    if (_responding || !ref.read(networkStatusProvider)) return;
    setState(() {
      _responding = true;
      _responseError = null;
    });
    try {
      await respondToHelp(ref, widget.listing.id);
      if (!mounted) return;
      refreshListings(ref);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.helpResponded)));
    } on Object catch (error) {
      if (mounted) setState(() => _responseError = error);
    } finally {
      if (mounted) setState(() => _responding = false);
    }
  }

  void _refresh() {
    setState(() => _responseError = null);
    refreshListings(ref);
  }

  Future<void> _refreshHelpRequest() async {
    _refresh();
    try {
      await ref.read(listingProvider(widget.listing.id).future);
    } on Object {
      // The listing provider exposes the error and retry action to the screen.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listing = widget.listing;
    final help = isHelpRequest(listing);
    final direction = skillDirectionOf(listing);
    final format = skillPreferredFormatOf(listing);
    final tags = listing.tags ?? const <String>[];
    final user = ref.watch(myProfileProvider).value;
    final owner = user?.id == listing.authorId;
    final participation = user != null && !owner
        ? ref.watch(listingParticipationProvider(listing.id))
        : null;
    final mine = participation?.value ?? const <InteractionOutput>[];
    final canApply =
        user != null &&
        (user.accountType == UserOutputAccountType.student ||
            (user.accountType == UserOutputAccountType.employee &&
                listing.audience != Audience.students));
    final online = ref.watch(networkStatusProvider);
    final canStart =
        canApply &&
        participation?.hasValue == true &&
        participation?.isLoading == false &&
        participation?.hasError == false &&
        !widget.refreshing &&
        widget.loadError == null;
    final responseError = _responseError;
    final conflict = responseError != null && isHelpConflict(responseError);
    final city = help ? lessonCity(ref, listing) : listing.cityTimezone;
    final executorName =
        user != null && !widget.refreshing && widget.loadError == null
        ? listing.helpExecutorName
        : null;

    final editable =
        owner &&
        !widget.refreshing &&
        widget.loadError == null &&
        (listing.status == ListingStatus.active ||
            listing.status == ListingStatus.busy) &&
        (!help || listing.expiresAt?.isAfter(clock.now()) == true);

    return ListingDetailPage(
      clubPageId: listing.clubPageId,
      title: listing.title,
      translationListing: listing,
      onRefresh: help ? _refreshHelpRequest : null,
      appBarActions: [
        if (!widget.refreshing &&
            widget.loadError == null &&
            ListingShareButton.available(listing))
          ListingShareButton(listing: listing),
        if (user != null &&
            !owner &&
            !widget.refreshing &&
            widget.loadError == null &&
            listing.status != ListingStatus.hidden &&
            listing.status != ListingStatus.draft)
          ReportContentButton(
            type: ComplaintTargetType.listing,
            id: listing.id,
            subject: listing.title,
          ),
      ],
      labels: [
        StatusLabel(
          data: StatusViewData(label: listingKindName(l, listing.kind)),
        ),
        if (direction != null)
          StatusLabel(
            data: StatusViewData(label: skillDirectionLabel(l, direction)),
          ),
        if (help && listing.status == ListingStatus.busy)
          StatusLabel(
            data: StatusViewData(
              label: executorName == null
                  ? l.helpExecutorFound
                  : l.helpSelectedExecutor(executorName),
              tone: NoticeTone.success,
            ),
          )
        else if (help || listing.status != ListingStatus.active)
          StatusLabel(data: listingStatusData(l, listing.status)),
      ],
      description: listing.description,
      author: AuthorViewData(
        name: listing.authorName,
        redactedLabel: l.listingStatusUnknown,
      ),
      authorTrailing: user != null && !owner
          ? ListingAuthorReviewsButton(authorId: listing.authorId)
          : null,
      favorite: FavoriteButton(listing: listing),
      gallery: ListingGallery(id: listing.id),
      chat: user != null && !owner
          ? ListingChatButton(
              recipientId: listing.authorId,
              listingId: listing.id,
            )
          : null,
      details: [
        if (format != null ||
            listing.pointsDurationMinutes != null ||
            tags.isNotEmpty ||
            (help && listing.helpLocation != null))
          ListingDetailCard(
            children: [
              if (listing.pointsDurationMinutes case final minutes?)
                Text(l.pointsTerms(formatPoints(l, minutes / 60))),
              if (format != null)
                Text(
                  '${l.skillPreferredFormat} · ${skillFormatLabel(l, format)}',
                ),
              if (tags.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [for (final tag in tags) Chip(label: Text(tag))],
                ),
              if (listing.helpLocation case final String location when help)
                Text('${l.helpLocation} · $location'),
            ],
          ),
        if (listing.trustMinCompleted > 0 || listing.trustNoUncontestedNoShows)
          ListingTrustRequirements(listing: listing),
        if (widget.loadError case final error?)
          InlineNotice(
            message: listingFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(onPressed: _refresh, child: Text(l.errorRetry)),
          ),
        if (listing.hiddenReason case final reason?)
          InlineNotice(
            message: l.listingHiddenReason(reason),
            tone: NoticeTone.warning,
          ),
        if (help)
          if (listing.expiresAt case final deadline?)
            DeadlineBanner(
              key: const Key('help-relevant-until'),
              message: l.helpRelevantUntil(
                formatCityTime(
                  deadline,
                  timezone: listing.cityTimezone,
                  city: city,
                  l10n: l,
                  includeDate: true,
                  alwaysShowZone: true,
                ),
              ),
            ),
        if (help &&
            listing.status == ListingStatus.busy &&
            !owner &&
            !mine.any(
              (item) => helpIsExecutor(item) || helpIsReserve(listing, item),
            ))
          InlineNotice(message: l.helpResponsesClosed),
        if (participation?.isLoading == true && mine.isEmpty)
          const LinearProgressIndicator(),
        if (participation?.error case final error?)
          InlineNotice(
            message: help
                ? helpFailureMessage(l, error)
                : _lessonFailure(l, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () =>
                  ref.invalidate(listingParticipationProvider(listing.id)),
              child: Text(l.errorRetry),
            ),
          ),
        if (responseError != null)
          InlineNotice(
            key: const Key('listing-error'),
            message: helpFailureMessage(l, responseError),
            tone: conflict ? NoticeTone.warning : NoticeTone.error,
            action: conflict
                ? TextButton(
                    onPressed: _refresh,
                    child: Text(l.helpRefreshRequest),
                  )
                : null,
          ),
        for (final item in mine)
          ListingDetailCard(
            key: ValueKey(item.id),
            children: [
              if (help) ...[
                if (helpIsExecutor(item))
                  InlineNotice(
                    key: Key('help-executor-${item.id}'),
                    message: l.helpYouAreExecutor,
                    tone: NoticeTone.success,
                  )
                else if (helpIsReserve(listing, item))
                  InlineNotice(
                    key: Key('help-reserve-${item.id}'),
                    message: l.helpReserveNotice,
                  )
                else if (item.status == InteractionStatus.pending &&
                    listing.status == ListingStatus.active)
                  InlineNotice(message: l.helpApplicationPending),
                ReservationTile(item: item, onListing: true),
              ] else
                LessonParticipationCard(item: item, listing: listing),
            ],
          ),
        if (owner) ...[
          IncomingList(key: _incomingKey, id: listing.id),
          if (editable)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('service-listing-edit'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => help
                        ? CreateHelpScreen(initial: listing)
                        : CreateSkillScreen(initial: listing),
                  ),
                ),
                child: Text(l.itemEditorEdit),
              ),
            ),
          if (listingCanBeCancelled(listing))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: CancelListingAction(
                item: listing,
                after: () => ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.listingCancelled))),
              ),
            ),
        ],
      ],
      actions: [
        if (owner && listingCanBeCancelled(listing))
          BusyAction(
            label: help ? l.helpViewResponses : l.skillViewLessons,
            onPressed: () {
              final target = _incomingKey.currentContext;
              if (target != null) Scrollable.ensureVisible(target);
            },
          ),
        if (help && canStart && helpCanRespond(listing, user.id, mine))
          BusyAction(
            key: const Key('help-respond'),
            label: l.helpRespond,
            busy: _responding,
            onPressed: conflict || !online ? null : _respond,
          ),
        if (!help &&
            canStart &&
            listing.status == ListingStatus.active &&
            !lessonHasActiveLesson(mine))
          FilledButton.icon(
            key: const Key('lesson-propose'),
            onPressed: online
                ? () => openLessonForm(context, ref, listing)
                : null,
            icon: const Icon(Icons.event_available_outlined),
            label: Text(l.lessonPropose),
          ),
      ],
    );
  }

  String _lessonFailure(AppLocalizations l, Object error) {
    final config = ref.watch(lessonConfigProvider);
    return lessonFailureMessage(
      l,
      error,
      minOptions: config.minOptions,
      maxOptions: config.maxOptions,
    );
  }
}
