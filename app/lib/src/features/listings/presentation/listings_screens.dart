import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/qr_summary.dart';
import '../../reviews/presentation/review_screen.dart';
import '../application/feed_filters.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';
import '../application/loan.dart';
import '../application/loan_config.dart';
import '../domain/event.dart';
import '../domain/feed.dart';
import '../domain/help.dart';
import '../domain/loan.dart';
import '../domain/purchase.dart';
import '../domain/skills.dart';
import 'attendance_screen.dart';
import 'cancellation.dart';
import 'event_no_show_screen.dart';
import 'event_screen.dart';
import 'exchange_widgets.dart';
import 'interaction_widgets.dart';
import 'lesson_widgets.dart';
import 'listing_photos.dart';
import 'loan_widgets.dart';
import 'meeting_screen.dart';
import 'my_screens.dart';
import 'no_meeting_screen.dart';
import 'no_show_screen.dart';
import 'publication_screen.dart';
import 'purchase_screen.dart';
import 'status_labels.dart';
import 'waitlist_widgets.dart';

export 'status_labels.dart';

// Compatibility for existing callers.
String listingName(AppLocalizations l, ListingStatus s) =>
    listingStatusLabel(l, s);
String interactionName(AppLocalizations l, InteractionStatus s) =>
    interactionStatusLabel(l, s);

String scopeName(AppLocalizations l, Visibility scope) => switch (scope) {
  VisibilityKnown(value: VisibilityValue.city) => l.listingsCity,
  VisibilityKnown(value: VisibilityValue.faculty) => l.profileFaculty,
  _ => l.profileDormitory,
};

/// Mutations keep the current page visible and explain Problem Details locally.
class ListingAction extends ConsumerStatefulWidget {
  const ListingAction({
    required this.label,
    required this.run,
    this.after,
    this.failureMessage = listingFailureMessage,
    this.enabled = true,
    this.buttonKey,
    super.key,
  });
  final String label;
  final bool enabled;
  final Key? buttonKey;
  final Future<void> Function() run;
  final VoidCallback? after;
  final String Function(AppLocalizations, Object) failureMessage;
  @override
  ConsumerState<ListingAction> createState() => _ListingActionState();
}

class _ListingActionState extends ConsumerState<ListingAction> {
  bool busy = false;
  String? error;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (error != null) Text(error!, key: const Key('listing-error')),
      FilledButton(
        key: widget.buttonKey,
        onPressed: busy || !widget.enabled
            ? null
            : () async {
                setState(() {
                  busy = true;
                  error = null;
                });
                try {
                  await widget.run();
                  if (!mounted) return;
                  refreshListings(ref);
                  widget.after?.call();
                } on InvalidListingForm {
                  // Field validators already explain what to fix.
                } on CancellationDismissed {
                  // The user kept the interaction.
                } catch (e) {
                  if (mounted) {
                    setState(
                      () => error = widget.failureMessage(context.l10n, e),
                    );
                  }
                } finally {
                  if (mounted) setState(() => busy = false);
                }
              },
        child: Text(widget.label),
      ),
    ],
  );
}

class FeedBody extends ConsumerStatefulWidget {
  const FeedBody({super.key});
  @override
  ConsumerState<FeedBody> createState() => _FeedBodyState();
}

class _FeedBodyState extends ConsumerState<FeedBody> {
  Visibility area = Visibility.city;
  String? error;
  bool loadingMore = false;
  final search = TextEditingController();
  Timer? debounce;

  @override
  void initState() {
    super.initState();
    search.text = ref.read(feedSearchProvider);
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    super.dispose();
  }

  void _search(String value) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => error = null);
      ref.read(feedSearchProvider.notifier).search(value);
    });
  }

  void _apply(FeedFilters filters) {
    setState(() => error = null);
    unawaited(ref.read(feedFilterSelectionProvider.notifier).apply(filters));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ref
        .watch(feedFilterSelectionProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(apiFailureMessage(l, e)),
                TextButton(
                  onPressed: () => ref.invalidate(feedFilterSelectionProvider),
                  child: Text(l.errorRetry),
                ),
              ],
            ),
          ),
          data: (filters) {
            final provider = listingFeedProvider(area);
            final query = ref.watch(feedSearchProvider);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    key: const Key('feed-search'),
                    controller: search,
                    onChanged: _search,
                    decoration: InputDecoration(
                      labelText: l.feedSearch,
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        key: const Key('feed-search-clear'),
                        tooltip: l.feedSearchClear,
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          debounce?.cancel();
                          search.clear();
                          setState(() => error = null);
                          ref.read(feedSearchProvider.notifier).search('');
                        },
                      ),
                    ),
                  ),
                ),
                FeedFiltersBar(
                  area: area,
                  filters: filters,
                  onAreaChanged: (value) => setState(() {
                    area = value;
                    error = null;
                  }),
                  onChanged: _apply,
                ),
                Expanded(
                  child: ref
                      .watch(provider)
                      .when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(apiFailureMessage(l, e)),
                              TextButton(
                                onPressed: () => ref.invalidate(provider),
                                child: Text(l.errorRetry),
                              ),
                            ],
                          ),
                        ),
                        data: (page) {
                          final split = query.isEmpty
                              ? splitPinned(page.items, clock.now())
                              : (
                                  pinned: <ListingOutput>[],
                                  ordinary: page.items,
                                );
                          return RefreshIndicator(
                            onRefresh: () async {
                              ref.invalidate(provider);
                              await ref.read(provider.future);
                            },
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                if (split.pinned.isNotEmpty) ...[
                                  Padding(
                                    key: const Key('feed-pinned-header'),
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      16,
                                      4,
                                    ),
                                    child: Text(
                                      l.feedPinned,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  for (final item in split.pinned)
                                    ListingTile(item: item),
                                  const Divider(),
                                ],
                                if (page.items.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      query.isEmpty
                                          ? l.listingsEmpty
                                          : l.feedSearchEmpty,
                                    ),
                                  ),
                                for (final item in split.ordinary)
                                  ListingTile(item: item),
                                if (error != null) Text(error!),
                                if (page.nextPage != null)
                                  TextButton(
                                    onPressed: loadingMore
                                        ? null
                                        : () async {
                                            setState(() {
                                              loadingMore = true;
                                              error = null;
                                            });
                                            try {
                                              await ref
                                                  .read(provider.notifier)
                                                  .more();
                                            } catch (e) {
                                              if (mounted) {
                                                setState(
                                                  () => error =
                                                      apiFailureMessage(l, e),
                                                );
                                              }
                                            } finally {
                                              if (mounted) {
                                                setState(
                                                  () => loadingMore = false,
                                                );
                                              }
                                            }
                                          },
                                    child: Text(l.listingsMore),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                ),
              ],
            );
          },
        );
  }
}

/// Scope and filters above the feed; every change is kept for the next run.
class FeedFiltersBar extends ConsumerWidget {
  const FeedFiltersBar({
    required this.area,
    required this.filters,
    required this.onAreaChanged,
    required this.onChanged,
    super.key,
  });

  /// Sentinel of the "all values" item of a dropdown.
  static const _all = 'all';

  final Visibility area;
  final FeedFilters filters;
  final ValueChanged<Visibility> onAreaChanged;
  final ValueChanged<FeedFilters> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final categories =
        ref.watch(listingCategoriesProvider).value ?? const <CategoryOutput>[];
    final cityId = ref.watch(myProfileProvider).value?.cityId;
    final dormitories = cityId == null
        ? const <CityPlaceOut>[]
        : ref.watch(dormitoriesProvider(cityId)).value ??
              const <CityPlaceOut>[];
    final kind = filters.kind?.apiValue ?? _all;
    final category = categories.any((item) => item.id == filters.categoryId)
        ? filters.categoryId!
        : _all;
    final dormitory = dormitories.any((item) => item.id == filters.dormitoryId)
        ? filters.dormitoryId!
        : _all;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          DropdownButton<Visibility>(
            key: const Key('feed-filter-area'),
            value: area,
            items: [
              for (final scope in const [
                Visibility.city,
                Visibility.faculty,
                Visibility.dormitory,
              ])
                DropdownMenuItem(
                  value: scope,
                  child: Text(scopeName(l, scope)),
                ),
            ],
            onChanged: (value) {
              if (value != null) onAreaChanged(value);
            },
          ),
          const SizedBox(width: 12),
          DropdownButton<String>(
            key: const Key('feed-filter-kind'),
            value: kind,
            items: [
              DropdownMenuItem(value: _all, child: Text(l.feedFilterAllKinds)),
              DropdownMenuItem(
                value: FeedKind.giveaway.apiValue,
                child: Text(l.listingKindGiveaway),
              ),
              DropdownMenuItem(
                value: FeedKind.exchange.apiValue,
                child: Text(l.listingKindExchange),
              ),
              DropdownMenuItem(
                value: FeedKind.loan.apiValue,
                child: Text(l.listingKindLoan),
              ),
              DropdownMenuItem(
                value: FeedKind.skill.apiValue,
                child: Text(l.listingKindSkill),
              ),
              DropdownMenuItem(
                value: FeedKind.publication.apiValue,
                child: Text(l.listingKindPublication),
              ),
              DropdownMenuItem(
                value: FeedKind.event.apiValue,
                child: Text(l.listingKindEvent),
              ),
              DropdownMenuItem(
                value: FeedKind.help.apiValue,
                child: Text(l.listingKindHelp),
              ),
              DropdownMenuItem(
                value: FeedKind.purchase.apiValue,
                child: Text(l.listingKindPurchase),
              ),
            ],
            onChanged: (value) => onChanged(
              filters.withKind(
                value == null || value == _all ? null : FeedKind.fromApi(value),
              ),
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<String>(
            key: const Key('feed-filter-category'),
            value: category,
            items: [
              DropdownMenuItem(
                value: _all,
                child: Text(l.feedFilterAllCategories),
              ),
              for (final item in categories)
                DropdownMenuItem(value: item.id, child: Text(item.name)),
            ],
            onChanged: (value) => onChanged(
              filters.withCategory(
                value == null || value == _all ? null : value,
              ),
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<String>(
            key: const Key('feed-filter-dormitory'),
            value: dormitory,
            items: [
              DropdownMenuItem(
                value: _all,
                child: Text(l.feedFilterAllDormitories),
              ),
              for (final item in dormitories)
                DropdownMenuItem(value: item.id, child: Text(item.name)),
            ],
            onChanged: (value) => onChanged(
              filters.withDormitory(
                value == null || value == _all ? null : value,
              ),
            ),
          ),
          if (!filters.isEmpty) ...[
            const SizedBox(width: 8),
            TextButton(
              key: const Key('feed-filters-reset'),
              onPressed: () => onChanged(FeedFilters.none),
              child: Text(l.feedFiltersReset),
            ),
          ],
        ],
      ),
    );
  }
}

class ListingTile extends ConsumerWidget {
  const ListingTile({required this.item, super.key});
  final ListingOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final publication = item.kind == 'publication';
    final event = item.kind == 'event';
    final help = isHelpRequest(item);
    final purchase = isPurchase(item);
    final loan = item.kind == loanKind;
    final seats = eventSeatsText(l, item.remainingPlaces);
    final skill = isSkillListing(item);
    final direction = skillDirectionOf(item);
    final kind = publication
        ? l.listingKindPublication
        : skill
        ? l.listingKindSkill
        : event
        ? l.listingKindEvent
        : help
        ? l.listingKindHelp
        : purchase
        ? l.listingKindPurchase
        : loan
        ? l.listingKindLoan
        : listingName(l, item.status);
    return Column(
      children: [
        ListTile(
          leading: ListingThumbnail(listing: item),
          title: Text(item.title),
          subtitle: Text(
            [
              item.authorName,
              kind,
              if (purchase) purchaseCollectedLabel(l, item),
              if (loan && item.loanDays != null)
                l.loanPeriodShort(item.loanDays!),
              if (event && seats.isNotEmpty) seats,
              if (direction != null) skillDirectionLabel(l, direction),
            ].join(' · '),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPinnedAt(item, clock.now()))
                Icon(Icons.push_pin, size: 18, semanticLabel: l.feedPinned),
              FavoriteButton(listing: item),
            ],
          ),
          onTap: () => context.push('/listings/${item.id}'),
        ),
        if (item.authorId == ref.watch(myProfileProvider).value?.id &&
            (item.status == ListingStatus.draft ||
                item.status == ListingStatus.expired))
          ListingOwnerActions(item: item),
      ],
    );
  }
}

class ListingScreen extends ConsumerWidget {
  const ListingScreen({required this.id, super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(l.listingDetails)),
      body: ref
          .watch(listingProvider(id))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(listingFailureMessage(l, e)),
                  TextButton(
                    onPressed: () => ref.invalidate(listingProvider(id)),
                    child: Text(l.errorRetry),
                  ),
                ],
              ),
            ),
            data: (item) {
              final publication = item.kind == 'publication';
              final event = item.kind == 'event';
              final exchange = item.kind == 'exchange';
              final skill = isSkillListing(item);
              final direction = skillDirectionOf(item);
              final help = isHelpRequest(item);
              final purchase = isPurchase(item);
              final loan = item.kind == loanKind;
              final pinned = isPinnedAt(item, clock.now());
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListingGallery(id: id),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      FavoriteButton(listing: item),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(child: Text(l.listingAuthor(item.authorName))),
                      if (user != null && item.authorId != user.id)
                        ListingChatButton(
                          recipientId: item.authorId,
                          listingId: id,
                        ),
                    ],
                  ),
                  if (user != null && item.authorId != user.id)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: () => context.push(
                          AppRoutes.userReviewsOf(item.authorId),
                        ),
                        child: Text(l.profileReputationAndReviews),
                      ),
                    ),
                  if (event) ...[
                    Text(listingKindName(l, item.kind)),
                    EventSummary(
                      listing: item,
                      showEmptySeats: item.authorId == user?.id,
                    ),
                  ] else if (loan) ...[
                    Text(listingKindName(l, item.kind)),
                    if (item.loanDays case final days?)
                      Text(
                        l.loanPeriodValue(days),
                        key: const Key('loan-period'),
                      ),
                  ] else if (publication || exchange || skill || purchase)
                    Text(listingKindName(l, item.kind))
                  else if (help)
                    Text(
                      '${listingKindName(l, item.kind)} · '
                      '${listingName(l, item.status)}',
                    )
                  else
                    Text(listingName(l, item.status)),
                  if (direction != null)
                    Text(skillDirectionLabel(l, direction)),
                  if (publication && pinned) ...[
                    Text(l.feedPinned),
                    Text(
                      l.feedPinnedUntil(
                        formatCityTime(
                          item.pinnedUntil!,
                          timezone: item.cityTimezone,
                          city: item.cityTimezone,
                          l10n: l,
                          includeDate: true,
                        ),
                      ),
                    ),
                  ],
                  Text(item.description),
                  if (purchase) PurchaseSummary(listing: item),
                  if (user != null && (event || purchase))
                    ListingGroupChatButton(
                      listingId: id,
                      kind: event
                          ? ListChatsKind.event
                          : ListChatsKind.purchase,
                    ),
                  if (help && item.expiresAt != null)
                    Text(
                      l.helpRelevantUntil(
                        formatCityTime(
                          item.expiresAt!,
                          timezone: item.cityTimezone,
                          city: item.cityTimezone,
                          l10n: l,
                          includeDate: true,
                        ),
                      ),
                      key: const Key('help-relevant-until'),
                    ),
                  if (item.hiddenReason != null)
                    Text(l.listingHiddenReason(item.hiddenReason!)),
                  if (publication && item.authorId == user?.id)
                    PublicationActions(item: item),
                  if (!publication &&
                      user != null &&
                      item.authorId == user.id &&
                      listingCanBeCancelled(item))
                    CancelListingAction(
                      item: item,
                      after: () => ScaffoldMessenger.maybeOf(context)
                          ?.showSnackBar(
                            SnackBar(content: Text(l.listingCancelled)),
                          ),
                    ),
                  if (!publication &&
                      !event &&
                      !skill &&
                      !help &&
                      !purchase &&
                      item.authorId == user?.id)
                    ListingOwnerActions(item: item),
                  if (event && item.authorId == user?.id)
                    EventOwnerActions(item: item),
                  if (event && item.authorId == user?.id)
                    EventAttendanceOwnerAction(item: item),
                  if (event && item.authorId != user?.id && user != null)
                    EventAttendanceParticipantAction(item: item),
                  if (event && user != null) EventNoShowAction(item: item),
                  if (event && item.authorId == user?.id)
                    EventParticipantsList(listingId: id),
                  if (event && item.authorId != user?.id && user != null)
                    EventSeatSection(listing: item),
                  if (!publication &&
                      !event &&
                      !exchange &&
                      !skill &&
                      !help &&
                      !purchase &&
                      item.authorId != user?.id &&
                      user != null)
                    ListingWaitlistSection(listing: item),
                  if (exchange && item.authorId == user?.id)
                    ExchangeOffersList(listing: item),
                  if (exchange && user != null && item.authorId != user.id)
                    ExchangeParticipation(listing: item),
                  if (!publication &&
                      !event &&
                      !exchange &&
                      !purchase &&
                      item.authorId == user?.id)
                    IncomingList(id: id),
                  if (purchase && item.authorId == user?.id)
                    PurchaseCompositionSection(listingId: id),
                  if (skill && user != null && item.authorId != user.id)
                    LessonParticipationSection(listing: item),
                  if (help && user != null && item.authorId != user.id)
                    HelpRequestSection(listing: item),
                  if (purchase && user != null && item.authorId != user.id)
                    PurchaseShareSection(listing: item),
                  if (!publication &&
                      !event &&
                      !exchange &&
                      !skill &&
                      !help &&
                      !purchase &&
                      user != null &&
                      item.authorId != user.id)
                    ListingParticipation(id: id),
                ],
              );
            },
          ),
    );
  }
}

/// The return period a new loan form starts with, in days.
const defaultLoanPeriodDays = 7;

class CreateListingScreen extends ConsumerStatefulWidget {
  const CreateListingScreen({this.initial, this.kind = 'giveaway', super.key});
  final ListingOutput? initial;

  /// The kind published by a new listing; an edited draft keeps its own.
  final String kind;
  @override
  ConsumerState<CreateListingScreen> createState() =>
      _CreateListingScreenState();
}

class _CreateListingScreenState extends ConsumerState<CreateListingScreen> {
  final form = GlobalKey<FormState>();
  final title = TextEditingController();
  final description = TextEditingController();

  /// The author's return period of a new loan, in days.
  final loanDays = TextEditingController(text: '$defaultLoanPeriodDays');

  /// Keys of repeated publications: a retry of the same form reuses its key.
  final _keys = LoanKeys();
  Visibility scope = Visibility.city;
  Audience audience = Audience.students;
  String? categoryId;
  bool saving = false;
  bool savingDraft = false;

  /// Set once the listing exists, so a retry only attaches the photos.
  ListingOutput? saved;

  @override
  void initState() {
    super.initState();
    final item = widget.initial;
    if (item != null) {
      title.text = item.title;
      description.text = item.description;
      scope = item.visibility;
      audience = item.audience;
      categoryId = item.categoryId;
      if (item.loanDays case final days?) loanDays.text = '$days';
      unawaited(_showAttachedPhotos(item.id));
    }
  }

  /// Shows the photos already attached to the listing being edited.
  Future<void> _showAttachedPhotos(String id) async {
    try {
      final photos = await ref.read(listingPhotosProvider(id).future);
      if (!mounted || ref.read(listingPhotoDraftProvider).isNotEmpty) return;
      ref.read(listingPhotoDraftProvider.notifier).attached(photos);
    } catch (_) {
      // The gallery simply starts empty; the form still works without it.
    }
  }

  Future<void> save({required bool draft}) async {
    savingDraft = draft;
    if (!form.currentState!.validate()) throw const InvalidListingForm();
    setState(() => saving = true);
    try {
      final api = ref.read(campusApiProvider);
      final item = widget.initial;
      final ListingOutput listing;
      if (item != null) {
        final current = saved ?? item;
        listing = saved = await api.listings.editListing(
          listingId: current.id,
          body: ListingEdit(
            title: title.text.trim(),
            description: description.text.trim(),
            version: current.version,
            categoryId: categoryId,
          ),
        );
      } else {
        final employee =
            ref.read(myProfileProvider).value?.accountType ==
            UserOutputAccountType.employee;
        final shared = GiveawayInput(
          title: title.text.trim(),
          description: description.text.trim(),
          visibility: scope,
          audience: employee ? Audience.community : audience,
          categoryId: categoryId,
          draft: draft,
        );
        if (saved case final existing?) {
          listing = existing;
        } else if (widget.kind == loanKind) {
          final period = _parsedLoanDays(ref.read(loanConfigProvider));
          if (period == null) throw const InvalidListingForm();
          final intent = _createIntent(draft: draft);
          final key = _keys.of(intent);
          listing = saved = await api.listings.publishLoan(
            body: LoanInput(
              title: shared.title,
              description: shared.description,
              visibility: shared.visibility,
              audience: shared.audience,
              categoryId: shared.categoryId,
              draft: shared.draft,
              loanDays: period,
            ),
            options: loanMutationOptions(key),
          );
          _keys.done(intent);
        } else {
          listing = saved = await (widget.kind == 'exchange'
              ? api.listings.publishExchange(body: shared)
              : api.listings.publishGiveaway(body: shared));
        }
      }
      // Rejected and failed photos are left out; the rest attach in order.
      final photos = ref.read(listingPhotoDraftProvider.notifier).readyIds;
      if (photos.isNotEmpty) {
        await api.photos.setListingPhotos(
          listingId: listing.id,
          body: PhotoOrder(fileIds: photos),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    loanDays.dispose();
    super.dispose();
  }

  /// The same form content repeats under one `Idempotency-Key`, so a retry
  /// after a lost response never publishes the loan twice; changed content is
  /// a new intent with its own key.
  String _createIntent({required bool draft}) => [
    'create',
    widget.kind,
    draft ? 'draft' : 'publish',
    title.text.trim(),
    description.text.trim(),
    if (widget.kind == loanKind) loanDays.text.trim(),
    categoryId ?? '',
    scope.toJson(),
    audience.toJson(),
  ].join('\u0000');

  /// The loan period of the form; the validator already reported a bad one.
  int? _parsedLoanDays(LoanConfig config) {
    final value = int.tryParse(loanDays.text.trim());
    if (value == null || value < 1 || value > config.maxPeriodDays) return null;
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final loanConfig = ref.watch(loanConfigProvider);
    final initial = widget.initial;
    // Keeps the signed photo list alive while the form loads the attached
    // photos: nothing else watches it on this screen any more.
    if (initial != null) ref.watch(listingPhotosProvider(initial.id));
    final user = ref.watch(myProfileProvider).value;
    final categories = ref.watch(listingCategoriesProvider);
    final photosBusy = ref.watch(
      listingPhotoDraftProvider.select((slots) => slots.any((s) => s.busy)),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.initial == null
              ? switch (widget.kind) {
                  'exchange' => l.exchangeCreateTitle,
                  loanKind => l.loanCreateTitle,
                  _ => l.listingCreate,
                }
              : l.listingEditDraft,
        ),
      ),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            categories.when(
              loading: () => const LinearProgressIndicator(),
              error: (error, _) => Column(
                children: [
                  Text(apiFailureMessage(l, error)),
                  TextButton(
                    onPressed: () => ref.invalidate(listingCategoriesProvider),
                    child: Text(l.errorRetry),
                  ),
                ],
              ),
              data: (items) => items.isEmpty
                  ? Text(l.listingCategoriesEmpty)
                  : DropdownButtonFormField<String>(
                      key: const Key('listing-category'),
                      initialValue: items.any((item) => item.id == categoryId)
                          ? categoryId
                          : null,
                      decoration: InputDecoration(labelText: l.listingCategory),
                      items: [
                        for (final item in items)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(item.name),
                          ),
                      ],
                      validator: (value) =>
                          (savingDraft && value == null) ||
                              items.any((item) => item.id == value)
                          ? null
                          : l.profileChoose,
                      onChanged: (value) => setState(() => categoryId = value),
                    ),
            ),
            TextFormField(
              key: const Key('listing-title'),
              controller: title,
              decoration: InputDecoration(labelText: l.listingTitle),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? l.signInNameRequired : null,
            ),
            TextFormField(
              key: const Key('listing-description'),
              controller: description,
              decoration: InputDecoration(labelText: l.listingDescription),
              minLines: 3,
              maxLines: null,
              validator: (v) =>
                  v == null || v.trim().isEmpty ? l.signInNameRequired : null,
            ),
            if (widget.kind == loanKind)
              if (initial == null)
                TextFormField(
                  key: const Key('loan-days'),
                  controller: loanDays,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: l.loanPeriodLabel,
                    helperText: l.loanPeriodHint(loanConfig.maxPeriodDays),
                  ),
                  validator: (value) {
                    final days = int.tryParse(value?.trim() ?? '');
                    if (days == null ||
                        days < 1 ||
                        days > loanConfig.maxPeriodDays) {
                      return l.loanPeriodInvalid(loanConfig.maxPeriodDays);
                    }
                    return null;
                  },
                )
              else
                Text(
                  l.loanPeriodFixed(initial.loanDays ?? 0),
                  key: const Key('loan-days-fixed'),
                ),
            DropdownButtonFormField<Visibility>(
              initialValue: scope,
              decoration: InputDecoration(labelText: l.listingScope),
              items: [
                for (final s in [
                  Visibility.city,
                  if (user?.facultyId != null ||
                      widget.initial?.visibility == Visibility.faculty)
                    Visibility.faculty,
                  if (user?.dormitoryId != null &&
                          user?.accountType == UserOutputAccountType.student ||
                      widget.initial?.visibility == Visibility.dormitory)
                    Visibility.dormitory,
                ])
                  DropdownMenuItem(value: s, child: Text(scopeName(l, s))),
              ],
              onChanged: widget.initial != null
                  ? null
                  : (v) => setState(() => scope = v!),
            ),
            DropdownButtonFormField<Audience>(
              key: ValueKey(
                'audience-${user?.accountType}-${widget.initial?.id}',
              ),
              initialValue: user?.accountType == UserOutputAccountType.employee
                  ? Audience.community
                  : audience,
              decoration: InputDecoration(labelText: l.listingAudience),
              items: [
                DropdownMenuItem(
                  value: Audience.students,
                  child: Text(l.listingStudents),
                ),
                DropdownMenuItem(
                  value: Audience.community,
                  child: Text(l.listingCommunity),
                ),
              ],
              onChanged:
                  widget.initial != null ||
                      user == null ||
                      user.accountType == UserOutputAccountType.employee
                  ? null
                  : (v) => setState(() => audience = v!),
            ),
            const ListingPhotosField(),
            if (photosBusy) Text(l.photoWait),
            if (widget.initial == null)
              ListingAction(
                label: l.listingPublish,
                enabled:
                    !saving &&
                    !photosBusy &&
                    user != null &&
                    (categories.value?.isNotEmpty ?? false),
                run: () => save(draft: false),
                after: () => context.pop(),
              ),
            ListingAction(
              label: widget.initial == null
                  ? l.listingSaveDraft
                  : l.listingSaveChanges,
              enabled: !saving && !photosBusy && user != null,
              run: () => save(draft: true),
              after: () => context.pop(),
            ),
          ],
        ),
      ),
    );
  }
}

class InvalidListingForm implements Exception {
  const InvalidListingForm();
}

class ReservationTile extends ConsumerWidget {
  const ReservationTile({required this.item, super.key});
  final InteractionOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = ref.watch(listingProvider(item.listingId));
    return Column(
      children: [
        ListTile(
          title: Text(listing.value?.title ?? context.l10n.listingDetails),
          subtitle: InteractionStatusText(item: item),
          onTap: () => context.push('/listings/${item.listingId}'),
        ),
        TimelineButton(item: item),
        if (listing.value case final value?)
          MeetingSummary(
            item: item,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
          ),
        if (listing.value case final value?)
          NoMeetingSummary(item: item, kind: value.kind),
        if (listing.value case final value?)
          QrConfirmationSummary(item: item, kind: value.kind),
        if (listing.value case final value?)
          NoShowSummary(
            item: item,
            kind: value.kind,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
            otherName: value.authorName,
          ),
        if (listing.value case final value?)
          LoanSummary(
            item: item,
            kind: value.kind,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
          ),
        if (listing.value case final value?)
          ReviewSummary(
            item: item,
            kind: value.kind,
            authorId: value.authorId,
            eventEndsAt: value.eventEndsAt,
          ),
        ParticipantCancel(item: item),
      ],
    );
  }
}

/// Lets the participant withdraw a pending or accepted interaction.
class ParticipantCancel extends ConsumerWidget {
  const ParticipantCancel({required this.item, super.key});
  final InteractionOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (item.participantId != ref.watch(myProfileProvider).value?.id ||
        (item.status != InteractionStatus.pending &&
            item.status != InteractionStatus.accepted)) {
      return const SizedBox.shrink();
    }
    return ListingAction(
      label: context.l10n.reservationCancel,
      run: () async {
        await ensureParticipantCancellation(
          context,
          ref,
          listingId: item.listingId,
          interactionId: item.id,
        );
        await ref
            .read(campusApiProvider)
            .listings
            .transitionInteraction(
              listingId: item.listingId,
              interactionId: item.id,
              body: const TransitionInput(status: InteractionStatus.cancelled),
            );
      },
    );
  }
}

class IncomingList extends ConsumerStatefulWidget {
  const IncomingList({required this.id, super.key});
  final String id;
  @override
  ConsumerState<IncomingList> createState() => _IncomingListState();
}

class _IncomingListState extends ConsumerState<IncomingList> {
  String? cursor;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listing = ref.watch(listingProvider(widget.id)).value;
    final skill = listing != null && isSkillListing(listing);
    final help = listing != null && isHelpRequest(listing);
    return ref
        .watch(incomingProvider(widget.id, cursor))
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Column(
            children: [
              Text(apiFailureMessage(l, e)),
              TextButton(
                onPressed: () =>
                    ref.invalidate(incomingProvider(widget.id, cursor)),
                child: Text(l.errorRetry),
              ),
            ],
          ),
          data: (page) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                help ? l.helpIncoming : l.listingIncoming,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (page.items.isEmpty) Text(l.listingsEmpty),
              for (final item in page.items)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.participantName),
                    InteractionStatusText(item: item),
                    if (help && helpIsExecutor(item))
                      Text(
                        l.helpExecutor,
                        key: Key('help-executor-${item.id}'),
                      ),
                    if (help && helpIsReserve(listing, item))
                      Text(l.helpReserve, key: Key('help-reserve-${item.id}')),
                    TimelineButton(item: item),
                    if (listing != null)
                      MeetingSummary(
                        item: item,
                        timezone: listing.cityTimezone,
                        city: listing.cityTimezone,
                      ),
                    if (listing != null)
                      NoMeetingSummary(item: item, kind: listing.kind),
                    if (listing != null)
                      QrConfirmationSummary(item: item, kind: listing.kind),
                    if (listing != null)
                      NoShowSummary(
                        item: item,
                        kind: listing.kind,
                        timezone: listing.cityTimezone,
                        city: listing.cityTimezone,
                        otherName: item.participantName,
                      ),
                    if (listing != null)
                      LoanSummary(
                        item: item,
                        kind: listing.kind,
                        timezone: listing.cityTimezone,
                        city: listing.cityTimezone,
                      ),
                    if (listing != null)
                      ReviewSummary(
                        item: item,
                        kind: listing.kind,
                        authorId: listing.authorId,
                        eventEndsAt: listing.eventEndsAt,
                      ),
                    if (listing != null && skill)
                      LessonOptionsCard(item: item, listing: listing),
                    if (listing != null && skill)
                      LessonRepeatButton(item: item, listing: listing),
                    if (item.status == InteractionStatus.pending)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final status in [
                            if (!skill &&
                                (!help ||
                                    listing.status == ListingStatus.active))
                              InteractionStatus.accepted,
                            InteractionStatus.rejected,
                          ])
                            ListingAction(
                              label: status == InteractionStatus.accepted
                                  ? help
                                        ? l.helpSelectExecutor
                                        : l.reservationAccept
                                  : l.reservationReject,
                              buttonKey: help
                                  ? Key(
                                      status == InteractionStatus.accepted
                                          ? 'help-select-${item.id}'
                                          : 'help-reject-${item.id}',
                                    )
                                  : null,
                              failureMessage: help
                                  ? helpFailureMessage
                                  : listingFailureMessage,
                              after:
                                  help && status == InteractionStatus.accepted
                                  ? () => ScaffoldMessenger.maybeOf(context)
                                        ?.showSnackBar(
                                          SnackBar(
                                            content: Text(l.helpSelected),
                                          ),
                                        )
                                  : null,
                              run: () async {
                                await ref
                                    .read(campusApiProvider)
                                    .listings
                                    .transitionInteraction(
                                      listingId: widget.id,
                                      interactionId: item.id,
                                      body: TransitionInput(status: status),
                                    );
                              },
                            ),
                        ],
                      ),
                  ],
                ),
              if (page.nextPage != null)
                TextButton(
                  onPressed: () => setState(() => cursor = page.nextPage),
                  child: Text(l.listingsMore),
                ),
              if (cursor != null)
                TextButton(
                  onPressed: () => setState(() => cursor = null),
                  child: Text(l.listingsFirst),
                ),
            ],
          ),
        );
  }
}

/// Cancels an own listing after showing the reason requirement and, when
/// accepted interactions exist, a dialog with a required explanation.
class CancelListingAction extends ConsumerStatefulWidget {
  const CancelListingAction({required this.item, this.after, super.key});

  final ListingOutput item;
  final VoidCallback? after;

  @override
  ConsumerState<CancelListingAction> createState() =>
      _CancelListingActionState();
}

class _CancelListingActionState extends ConsumerState<CancelListingAction> {
  bool busy = false;
  String? error;

  Future<void> _cancel() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final preview = await ref
          .read(campusApiProvider)
          .listings
          .listingCancellationPreview(listingId: widget.item.id);
      if (!mounted) return;
      if (!preview.canCancel) {
        setState(() => error = context.l10n.listingTransitionConflict);
        return;
      }
      final reason = await showListingCancellationDialog(
        context,
        preview: preview,
      );
      if (reason == null || !mounted) return;
      await ref
          .read(campusApiProvider)
          .listings
          .cancelListing(
            listingId: widget.item.id,
            body: CancelListingInput(reason: reason.isEmpty ? null : reason),
          );
      if (!mounted) return;
      refreshListings(ref);
      widget.after?.call();
    } catch (e) {
      if (mounted) {
        setState(() => error = listingFailureMessage(context.l10n, e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (error != null) Text(error!, key: const Key('listing-cancel-error')),
      FilledButton(
        key: const Key('listing-cancel'),
        onPressed: busy ? null : _cancel,
        child: Text(context.l10n.listingCancel),
      ),
    ],
  );
}

class ListingOwnerActions extends ConsumerWidget {
  const ListingOwnerActions({required this.item, super.key});
  final ListingOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return Wrap(
      spacing: 8,
      children: [
        if (item.status == ListingStatus.draft)
          TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    CreateListingScreen(initial: item, kind: item.kind),
              ),
            ),
            child: Text(l.listingEditDraft),
          ),
        if (item.status == ListingStatus.draft ||
            item.status == ListingStatus.expired)
          ListingAction(
            label: item.status == ListingStatus.draft
                ? l.listingPublish
                : l.listingRepublish,
            run: () async {
              await ref
                  .read(campusApiProvider)
                  .listings
                  .publishListing(listingId: item.id);
            },
          ),
        if (!isSkillListing(item) &&
            (item.status == ListingStatus.active ||
                item.status == ListingStatus.busy))
          ListingAction(
            label: l.listingExtend,
            after: () =>
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.listingExtended))),
            run: () async {
              await ref
                  .read(campusApiProvider)
                  .listings
                  .extendListing(listingId: item.id);
            },
          ),
      ],
    );
  }
}

String listingFailureMessage(
  AppLocalizations l,
  Object error,
) => switch (ApiFailure.from(error)) {
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingConflict),
  ) =>
    l.listingTransitionConflict,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingCancelReasonRequired),
  ) =>
    l.listingCancelReasonMissing,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingCancelReasonInvalid),
  ) =>
    l.listingCancelReasonInvalid,
  ProblemFailure(status: 404) => l.listingUnavailable,
  _ => apiFailureMessage(l, error),
};

class ListingParticipation extends ConsumerWidget {
  const ListingParticipation({required this.id, super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(listingParticipationProvider(id))
      .when(
        loading: () => const LinearProgressIndicator(),
        error: (e, _) => Column(
          children: [
            Text(listingFailureMessage(context.l10n, e)),
            TextButton(
              onPressed: () => ref.invalidate(listingParticipationProvider(id)),
              child: Text(context.l10n.errorRetry),
            ),
          ],
        ),
        data: (items) => Column(
          children: [for (final item in items) ReservationTile(item: item)],
        ),
      );
}

/// The participant's state and actions on a help request: respond, wait for
/// the author, or stay in the reserve behind the selected executor.
class HelpRequestSection extends ConsumerWidget {
  const HelpRequestSection({required this.listing, super.key});

  final ListingOutput listing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final me = ref.watch(myProfileProvider).value?.id;
    return ref
        .watch(listingParticipationProvider(listing.id))
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(helpFailureMessage(l, e)),
              TextButton(
                onPressed: () =>
                    ref.invalidate(listingParticipationProvider(listing.id)),
                child: Text(l.errorRetry),
              ),
            ],
          ),
          data: (items) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in items) ...[
                ReservationTile(item: item),
                if (helpIsExecutor(item))
                  Text(
                    l.helpYouAreExecutor,
                    key: Key('help-executor-${item.id}'),
                  ),
                if (helpIsReserve(listing, item))
                  Text(
                    l.helpReserveNotice,
                    key: Key('help-reserve-${item.id}'),
                  ),
                if (item.status == InteractionStatus.pending &&
                    listing.status == ListingStatus.active)
                  Text(l.helpApplicationPending),
              ],
              if (helpCanRespond(listing, me, items))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ListingAction(
                    label: l.helpRespond,
                    buttonKey: const Key('help-respond'),
                    failureMessage: helpFailureMessage,
                    after: () => ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(SnackBar(content: Text(l.helpResponded))),
                    run: () async {
                      await ref
                          .read(campusApiProvider)
                          .listings
                          .respondToHelp(listingId: listing.id);
                    },
                  ),
                ),
            ],
          ),
        );
  }
}
