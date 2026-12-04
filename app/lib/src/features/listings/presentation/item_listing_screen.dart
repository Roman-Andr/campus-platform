import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../communities/community_screens.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../profile/application/my_profile.dart';
import '../../translation/presentation/translatable_text.dart';
import '../application/listings.dart';
import '../application/waitlist.dart';
import '../domain/loan.dart';
import 'cancellation.dart';
import 'components/food_time_left.dart';
import 'components/listing_translation.dart';
import 'components/listing_trust.dart';
import 'components/service_listing_layout.dart';
import 'exchange_widgets.dart';
import 'listing_photos.dart';
import 'listing_share_button.dart';
import 'listings_screens.dart';
import 'my_screens.dart';
import 'view_data/listing_status_data.dart';
import 'waitlist_widgets.dart';

const _metadataPadding = EdgeInsets.symmetric(
  horizontal: CampusSpace.md,
  vertical: CampusSpace.sm,
);

bool _canParticipate(UserOutput user, ListingOutput item) {
  final student = user.accountType == UserOutputAccountType.student;
  if (!student &&
      (user.accountType != UserOutputAccountType.employee ||
          item.audience != Audience.community)) {
    return false;
  }
  if (item.visibility == Visibility.university) return true;
  if (item.cityId != user.cityId) return false;
  return switch (item.visibility) {
    VisibilityKnown(value: VisibilityValue.dormitory) =>
      item.dormitoryId != null &&
          user.confirmedAreaId(AreaKind.dormitory) == item.dormitoryId,
    VisibilityKnown(value: VisibilityValue.faculty) =>
      item.facultyId != null &&
          user.confirmedAreaId(AreaKind.faculty) == item.facultyId,
    VisibilityKnown(value: VisibilityValue.city) => true,
    _ => false,
  };
}

bool isItemListing(ListingOutput listing) => switch (listing.kind) {
  'giveaway' || 'exchange' || loanKind => true,
  _ => false,
};

class ItemListingScreen extends ConsumerStatefulWidget {
  const ItemListingScreen({
    required this.item,
    required this.fresh,
    this.loadError,
    super.key,
  });

  final ListingOutput item;
  final bool fresh;
  final Object? loadError;

  @override
  ConsumerState<ItemListingScreen> createState() => _ItemListingScreenState();
}

class _ItemListingScreenState extends ConsumerState<ItemListingScreen> {
  final _arrangement = GlobalKey();
  final _incoming = GlobalKey();
  final _offer = GlobalKey();
  final _feedback = GlobalKey();
  Object? _actionError;
  bool? _sendingJoin;
  int? _failedVersion;
  bool _failedJoin = false;

  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(ItemListingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item.expiresAt != oldWidget.item.expiresAt) _scheduleExpiry();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final left = widget.item.expiresAt?.difference(clock.now());
    if (left != null && left > Duration.zero) {
      _expiry = Timer(left, () {
        setState(() {});
        ref.invalidate(listingProvider(widget.item.id));
      });
    }
  }

  void _reveal(GlobalKey key) {
    if (key.currentContext case final target?) {
      unawaited(
        Scrollable.ensureVisible(
          target,
          duration: CampusMotion.duration(context, CampusMotion.transition),
          curve: CampusMotion.curve,
        ),
      );
    }
  }

  void _retry() {
    setState(() {
      _actionError = null;
      _failedVersion = null;
    });
    refreshListings(ref);
  }

  Future<void> _request({required bool join}) async {
    if (_sendingJoin != null || !ref.read(networkStatusProvider)) return;
    final item = widget.item;
    setState(() {
      _sendingJoin = join;
      _actionError = null;
      _failedVersion = null;
    });
    try {
      final api = ref.read(campusApiProvider).listings;
      if (join) {
        await api.joinListingWaitlist(listingId: item.id);
      } else {
        await api.reserveGiveaway(listingId: item.id);
      }
      if (mounted) refreshListings(ref);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _failedJoin = join;
        if (ApiFailure.from(error) case ProblemFailure(status: 409)) {
          _failedVersion = item.version;
        }
      });
      if (_failedVersion != null) refreshListings(ref);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(_feedback);
      });
    } finally {
      if (mounted) setState(() => _sendingJoin = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final l = context.l10n;
    final exchange = item.kind == 'exchange';
    final me = ref.watch(myProfileProvider).value;
    final owner = me?.id == item.authorId;
    final online = ref.watch(networkStatusProvider);
    final privateStatus =
        item.status == ListingStatus.hidden ||
        item.status == ListingStatus.draft;
    final live =
        item.status == ListingStatus.active ||
        item.status == ListingStatus.busy;
    final unexpired = item.expiresAt?.isAfter(clock.now()) ?? false;
    final canParticipate = me != null && _canParticipate(me, item);
    final authorKnown = item.authorName.trim().isNotEmpty;
    final canChange = online && widget.fresh;
    final mine = me != null && !owner
        ? ref.watch(
            exchange
                ? exchangeOffersProvider(item.id)
                : listingParticipationProvider(item.id),
          )
        : null;
    final arrangements = mine?.value ?? const <InteractionOutput>[];
    final current = activeListingInteraction(arrangements);
    final waitlist =
        !exchange &&
            canParticipate &&
            !owner &&
            live &&
            (mine?.hasValue == true && current == null)
        ? ref.watch(myWaitlistEntryProvider(item.id))
        : null;
    final entry = waitlist?.value;
    final offered = entry?.status == WaitlistStatus.offered;
    final canStart =
        widget.fresh &&
        canParticipate &&
        !owner &&
        unexpired &&
        live &&
        mine is AsyncData<List<InteractionOutput>> &&
        !mine.isLoading &&
        current == null;
    final actionError = _actionError;
    final offerHeld =
        actionError != null &&
        switch (ApiFailure.from(actionError)) {
          ProblemFailure(
            code: ProblemCodeKnown(value: ProblemCodeValue.listingOfferPending),
          ) =>
            true,
          _ => false,
        };
    final join =
        _sendingJoin ?? (item.status == ListingStatus.busy || offerHeld);
    final canRequest =
        canStart &&
        !exchange &&
        waitlist is AsyncData<WaitlistEntryOutput?> &&
        !waitlist.isLoading &&
        entry == null &&
        (_failedVersion != item.version ||
            (offerHeld && item.status == ListingStatus.active));
    final canOffer =
        canStart && exchange && item.status == ListingStatus.active;
    final participant = current != null;
    final chat =
        authorKnown &&
        canChange &&
        me != null &&
        !owner &&
        (live && unexpired || participant) &&
        (me.accountType == UserOutputAccountType.student ||
            me.accountType == UserOutputAccountType.employee);
    final ownerActions = widget.fresh && owner && item.purgedAt == null;
    final ownerList = owner && item.status != ListingStatus.draft;
    final incoming = ownerList
        ? exchange
              ? ref.watch(exchangeOffersProvider(item.id)).value
              : ref.watch(incomingProvider(item.id, null)).value?.items
        : null;
    final buttonStyle = CampusButtonStyles.branded(context, compact: true);
    final actions = <Widget>[
      if (participant)
        BusyAction(
          style: buttonStyle,
          label: l.itemMyArrangement,
          onPressed: () => _reveal(_arrangement),
        ),
      if (incoming?.isNotEmpty == true)
        BusyAction(
          style: buttonStyle,
          label: exchange ? l.exchangeOfferTitle : l.listingIncoming,
          onPressed: () => _reveal(_incoming),
        ),
      if (offered)
        BusyAction(
          style: buttonStyle,
          label: l.offerTitle,
          onPressed: () => _reveal(_offer),
        ),
      if (canOffer)
        BusyAction(
          style: buttonStyle,
          key: const Key('item-propose-exchange'),
          label: l.itemProposeExchange,
          onPressed: !online
              ? null
              : () => unawaited(
                  showCampusSheet<void>(
                    context: context,
                    builder: (context) => Padding(
                      padding: CampusSpace.section,
                      child: ExchangeOfferForm(
                        listing: item,
                        onSent: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ),
                ),
        ),
      if (canRequest)
        BusyAction(
          style: buttonStyle,
          key: join
              ? Key('waitlist-join-${item.id}')
              : const Key('item-reserve'),
          label: join ? l.waitlistJoin : l.listingReserve,
          busy: _sendingJoin != null,
          onPressed: online ? () => unawaited(_request(join: join)) : null,
        ),
      if (chat)
        Center(
          child: ListingChatButton(
            recipientId: item.authorId,
            listingId: item.id,
            label: l.itemAskAuthor,
          ),
        ),
    ];

    return ListingDetailLayout(
      appBar: AppBar(
        leading: listingBackButton(context),
        centerTitle: true,
        title: Text(l.itemDetailTitle),
        actions: [
          if (widget.fresh && ListingShareButton.available(item))
            ListingShareButton(listing: item),
          if (canChange && me != null && !owner && !privateStatus)
            FavoriteButton(listing: item, bookmark: true),
          if (canChange && me != null && !owner && !privateStatus)
            ReportContentButton(
              type: ComplaintTargetType.listing,
              id: item.id,
              subject: item.title,
            ),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.md,
        children: [
          _ItemHeader(
            clubPageId: item.clubPageId,
            gallery: ListingGallery(id: item.id, immersive: true),
            listing: item,
            kindLabel: listingKindName(l, item.kind),
            status: item.status == ListingStatus.active && unexpired
                ? null
                : listingStatusData(
                    l,
                    live && !unexpired ? ListingStatus.expired : item.status,
                  ),
            author: AuthorViewData(
              name: authorKnown ? item.authorName : null,
              redactedLabel: l.itemAuthorUnavailable,
            ),
            authorAction: canChange && me != null && !owner && authorKnown
                ? IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: l.profileReputationAndReviews,
                    onPressed: () =>
                        context.push(AppRoutes.userReviewsOf(item.authorId)),
                  )
                : null,
            scope: _scope(context),
            loanPeriod: item.loanDays == null
                ? null
                : l.loanPeriodValue(item.loanDays!),
          ),
          if (item.trustMinCompleted > 0 || item.trustNoUncontestedNoShows)
            ListingTrustRequirements(listing: item),
          if (item.hiddenReason case final reason?)
            InlineNotice(
              message: l.listingHiddenReason(reason),
              tone: NoticeTone.warning,
            ),
          if (item.expiresAt case final deadline? when item.isFood && live)
            FoodTimeLeft(deadline),
          if (widget.loadError case final error?)
            InlineNotice(
              message: listingFailureMessage(l, error),
              tone: NoticeTone.error,
              action: TextButton(onPressed: _retry, child: Text(l.errorRetry)),
            ),
          if (actionError != null)
            InlineNotice(
              key: _feedback,
              message: _failedJoin || offerHeld
                  ? waitlistFailureMessage(l, actionError)
                  : apiFailureMessage(l, actionError),
              tone: NoticeTone.warning,
              action: TextButton(onPressed: _retry, child: Text(l.errorRetry)),
            ),
          if (waitlist?.error case final error?)
            InlineNotice(
              message: waitlistFailureMessage(l, error),
              tone: NoticeTone.error,
              action: TextButton(onPressed: _retry, child: Text(l.errorRetry)),
            ),
          if (entry case final offered?
              when offered.status == WaitlistStatus.offered)
            PlaceOfferCard(
              key: _offer,
              entry: offered,
              allowChanges: canChange && unexpired,
            ),
          if (entry case final waiting?
              when waiting.status == WaitlistStatus.waiting)
            ListingDetailCard(
              children: [
                WaitlistQueueControls(entry: waiting, allowChanges: canChange),
              ],
            ),
          if (me != null && !owner)
            Column(
              key: _arrangement,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (exchange)
                  ExchangeParticipation(listing: item, allowChanges: canChange)
                else
                  ListingParticipation(id: item.id, allowChanges: canChange),
              ],
            ),
          if (ownerList)
            Column(
              key: _incoming,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (exchange)
                  ExchangeOffersList(
                    listing: item,
                    allowChanges: canChange && unexpired,
                  )
                else
                  IncomingList(
                    id: item.id,
                    allowChanges: canChange && live && unexpired,
                  ),
              ],
            ),
          if (ownerActions) ...[
            if (unexpired || !live)
              ListingOwnerActions(item: item, hideUnavailable: true),
            if (listingCanBeCancelled(item))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: CancelListingAction(
                  item: item,
                  after: () => ScaffoldMessenger.maybeOf(
                    context,
                  )?.showSnackBar(SnackBar(content: Text(l.listingCancelled))),
                ),
              ),
          ],
        ],
      ),
      actions: actions,
    );
  }

  String _scope(BuildContext context) {
    final item = widget.item;
    final l = context.l10n;
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((city) => city.id == item.cityId)
        .firstOrNull;
    final place = switch (item.visibility) {
      VisibilityKnown(value: VisibilityValue.dormitory)
          when item.dormitoryId != null =>
        ref
            .watch(dormitoriesProvider(item.cityId))
            .value
            ?.where((place) => place.id == item.dormitoryId)
            .firstOrNull
            ?.name,
      VisibilityKnown(value: VisibilityValue.faculty)
          when item.facultyId != null =>
        ref
            .watch(facultiesProvider(item.cityId))
            .value
            ?.where((place) => place.id == item.facultyId)
            .firstOrNull
            ?.name,
      VisibilityKnown(value: VisibilityValue.city) => city?.name,
      _ => null,
    };
    return place ??
        switch (item.visibility) {
          VisibilityKnown(value: VisibilityValue.university) =>
            l.itemScopeUniversity,
          VisibilityKnown() => scopeName(l, item.visibility),
          _ => l.listingStatusUnknown,
        };
  }
}

class _ItemHeader extends StatelessWidget {
  const _ItemHeader({
    required this.gallery,
    required this.listing,
    required this.clubPageId,
    required this.kindLabel,
    required this.status,
    required this.author,
    required this.authorAction,
    required this.scope,
    required this.loanPeriod,
  });

  final Widget gallery;
  final ListingOutput listing;
  final String? clubPageId;
  final String kindLabel;
  final StatusViewData? status;
  final AuthorViewData author;
  final Widget? authorAction;
  final String scope;
  final String? loanPeriod;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        gallery,
        Wrap(
          spacing: CampusSpace.sm,
          runSpacing: CampusSpace.xs,
          children: [
            StatusLabel(data: StatusViewData(label: kindLabel)),
            if (status case final value?) StatusLabel(data: value),
            if (clubPageId case final pageId?) ClubListingLink(pageId: pageId),
          ],
        ),
        TranslatableText(
          original: listing.title,
          objectId: listingTranslationId(listing),
          source: TranslationSource.listingTitle,
          buildText: (_, value) => Semantics(
            header: true,
            child: Text(
              value,
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        TranslatableText(
          original: listing.description,
          objectId: listingTranslationId(listing),
          source: TranslationSource.listingDescription,
          buildText: (_, value) => Text(value, style: text.bodyMedium),
        ),
        if (listing.exchangeTerms case final terms? when terms.isNotEmpty) ...[
          const SizedBox(height: CampusSpace.sm),
          SectionHeading(title: context.l10n.itemExchangeTerms),
          TranslatableText(
            original: terms,
            objectId: listingTranslationId(listing),
            source: TranslationSource.listingExchangeTerms,
            buildText: (_, value) => Text(value, style: text.bodyMedium),
          ),
        ],
        const SizedBox(height: CampusSpace.sm),
        ListingDetailCard(
          margin: EdgeInsets.zero,
          padding: _metadataPadding,
          children: [
            DefaultTextStyle.merge(
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              child: AuthorRow(data: author, trailing: authorAction),
            ),
          ],
        ),
        ListingDetailCard(
          margin: EdgeInsets.zero,
          padding: _metadataPadding,
          children: [ScopeBadge(label: scope, icon: Icons.place_outlined)],
        ),
        if (loanPeriod case final period?)
          ListingDetailCard(
            margin: EdgeInsets.zero,
            padding: _metadataPadding,
            children: [
              ScopeBadge(
                key: const Key('loan-period'),
                label: period,
                icon: Icons.calendar_today_outlined,
              ),
            ],
          ),
      ],
    );
  }
}
