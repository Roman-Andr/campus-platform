import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/realtime/realtime_status_view.dart';
import '../../listings/application/listings.dart'
    show listingProvider, refreshInteractionLists;
import '../../profile/application/my_profile.dart';
import '../../profile/application/profile_reputation.dart';
import '../application/review.dart';
import '../domain/review.dart';
import 'review_composer.dart';
import 'review_interaction_header.dart';
import 'review_view.dart';

/// Route of the review of [interactionId] of [listingId].
String reviewPath(String listingId, String interactionId) =>
    '/listings/$listingId/interactions/$interactionId/review';

/// Entry point to the review of a completed interaction.
///
/// It is offered for every scenario that has reviews and only after the
/// interaction is completed, which for an event is the end of the listing:
/// the server decides who may write, change and answer a review, so the card
/// itself stays cheap and does not ask for the state of every row. A
/// participant of an event is told that the organiser is reviewed there, not
/// the other way round.
class ReviewSummary extends ConsumerWidget {
  const ReviewSummary({
    required this.item,
    required this.kind,
    required this.authorId,
    this.eventEndsAt,
    super.key,
  });

  final InteractionOutput item;

  /// Kind of the listing the interaction belongs to.
  final String kind;

  /// The author of the listing, the other side of the interaction.
  final String authorId;

  /// When the event ends; an event interaction carries no completion of its
  /// own, so the end of the listing is the moment it becomes reviewable.
  final DateTime? eventEndsAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (!reviewAvailable(kind, item, eventEndsAt: eventEndsAt)) {
      return const SizedBox.shrink();
    }
    final me = ref.watch(myProfileProvider).value?.id;
    // Only the two participants see the card; the interaction row is shown
    // to them alone, but a stale row of a former participant must not keep
    // an entry the server would refuse.
    final organizer = me != null && me == authorId;
    if (me != null && me != item.participantId && !organizer) {
      return const SizedBox.shrink();
    }
    final oneWay = kind == 'event';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
      child: AccentSurface(
        key: Key('review-summary-${item.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeading(title: l.reviewSummaryTitle),
            Text(
              oneWay && organizer
                  ? l.reviewSummaryOrganizerHint
                  : l.reviewSummaryHint,
            ),
            TextButton.icon(
              key: Key('review-open-${item.id}'),
              onPressed: () => context.push(
                reviewPath(item.listingId, item.id),
                extra: organizer ? item.participantName : null,
              ),
              icon: const Icon(Icons.rate_review_outlined),
              label: Text(l.reviewSummaryAction),
            ),
          ],
        ),
      ),
    );
  }
}

/// The review of one interaction: the own one while it is hidden, the form,
/// the revealed reviews of both sides and the single answer of the addressee.
///
/// Every flag comes from the server: the window, the event one-way rule, the
/// participant check and whether the own review may still be changed. The
/// screen reloads the state after every attempt, including a refused one, and
/// wakes it up on a realtime publication, so a review written on another
/// device or a reveal that has just happened are never hidden. The
/// `Idempotency-Key` of one intent is kept until it succeeds, so a repeat
/// after a lost connection is applied once.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({
    required this.listingId,
    required this.interactionId,
    super.key,
  });

  final String listingId;

  final String interactionId;

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen>
    with WidgetsBindingObserver {
  final _keys = MutationKeys();
  final _textController = TextEditingController();
  final _replyController = TextEditingController();
  Timer? _revealTimer;
  int _rating = 0;
  final _tags = <String>{};
  bool _busy = false;
  bool _editing = false;
  String? _error;
  String? _message;

  (String, String) get _ids => (widget.listingId, widget.interactionId);

  InteractionReviewProvider get _provider => interactionReviewProvider(_ids);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revealTimer?.cancel();
    _textController.dispose();
    _replyController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A review written on another device and a reveal that happened while
    // the app was in the background are reread on return.
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await ref.read(_provider.notifier).sync();
  }

  /// Reloads exactly when the review window closes, so the hidden reviews
  /// appear without waiting for the next wakeup.
  void _scheduleReveal(ReviewStateOutput state) {
    _revealTimer?.cancel();
    final closesAt = state.windowClosesAt;
    if (closesAt == null) return;
    final left = closesAt.difference(clock.now());
    if (left <= Duration.zero) return;
    _revealTimer = Timer(left, () {
      if (mounted) unawaited(_refresh());
    });
  }

  void _startEditing(ReviewOutput review) {
    setState(() {
      _editing = true;
      _rating = review.rating;
      _tags
        ..clear()
        ..addAll(review.tags);
      _textController.text = review.text ?? '';
      _error = null;
      _message = null;
    });
  }

  /// The key of one review intent: the same stars, tags and text repeated
  /// after a dropped connection keep it; any change starts a new attempt.
  String _intent(ReviewStateOutput state, {required bool editing}) {
    final tags = _tags.toList()..sort();
    return 'review:${state.interactionId}:${editing ? 'edit' : 'create'}:'
        '$_rating:${tags.join(',')}:${_textController.text.trim()}';
  }

  Future<void> _submit(ReviewStateOutput state) async {
    final l = context.l10n;
    if (_busy) return;
    if (_rating < 1) {
      setState(() => _error = l.reviewRatingRequired);
      return;
    }
    final editing = reviewMine(state) != null;
    final intent = _intent(state, editing: editing);
    final text = _textController.text.trim();
    final tags = _tags.toList();
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final notifier = ref.read(_provider.notifier);
      final updated = editing
          ? await notifier.edit(
              rating: _rating,
              tags: tags,
              text: text.isEmpty ? null : text,
              idempotencyKey: _keys.of(intent),
            )
          : await notifier.create(
              rating: _rating,
              tags: tags,
              text: text.isEmpty ? null : text,
              idempotencyKey: _keys.of(intent),
            );
      _keys.done(intent);
      if (!mounted) return;
      refreshInteractionLists(ref);
      refreshUserReviews(ref);
      final review = reviewMine(updated);
      if (review != null) {
        ref.invalidate(profileReputationProvider(review.authorId));
        ref.invalidate(profileReputationProvider(review.subjectId));
      }
      setState(() {
        _editing = false;
        _message = l.reviewSaved;
        _rating = 0;
        _tags.clear();
        _textController.clear();
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = reviewFailureMessage(l, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reply(ReviewStateOutput state) async {
    final l = context.l10n;
    final text = _replyController.text.trim();
    if (_busy) return;
    if (text.isEmpty) {
      setState(() => _error = l.reviewReplyRequired);
      return;
    }
    final intent = 'review-reply:${state.interactionId}:$text';
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(_provider.notifier)
          .reply(text: text, idempotencyKey: _keys.of(intent));
      _keys.done(intent);
      if (!mounted) return;
      refreshInteractionLists(ref);
      refreshUserReviews(ref);
      _replyController.clear();
      setState(() => _message = l.reviewReplied);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = reviewFailureMessage(l, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    ref.listen<bool>(networkStatusProvider, (previous, next) {
      if (previous == false && next) unawaited(_refresh());
    });
    ref.listen(_provider, (previous, next) {
      final value = next.value;
      if (value != null) _scheduleReveal(value);
    });
    final review = ref.watch(_provider);
    final listing = ref.watch(listingProvider(widget.listingId)).value;
    if (review case AsyncData(value: final state)) {
      return _content(state, listing, l);
    }
    return FlowScaffold(
      title: l.reviewTitle,
      titleInAppBar: true,
      contentPadding: CampusSpace.page,
      pinFooter: true,
      footer: [
        if (review.hasError)
          FilledButton(
            onPressed: () => ref.invalidate(_provider),
            child: Text(l.errorRetry),
          ),
      ],
      children: [
        if (review case AsyncError(:final error))
          InlineNotice(
            message: reviewFailureMessage(l, error),
            tone: NoticeTone.error,
          )
        else
          LinearProgressIndicator(semanticsLabel: l.reviewTitle),
      ],
    );
  }

  Widget _content(
    ReviewStateOutput state,
    ListingOutput? listing,
    AppLocalizations l,
  ) {
    final cityTime = reviewCityTime(
      listing,
      l,
      deviceLocation: ref.watch(reviewDeviceLocationProvider),
    );
    final phase = reviewPhaseOf(state);
    final mine = reviewMine(state);
    final editing = _editing && phase == ReviewPhase.editable;
    final composing = phase == ReviewPhase.form || editing;
    final intro = state.oneWay
        ? (state.canReview ? l.reviewEventPublication : l.reviewIntroOneWay)
        : l.reviewIntro;
    return FlowScaffold(
      title: composing && !editing ? l.reviewComposeTitle : l.reviewTitle,
      titleInAppBar: true,
      contentPadding: CampusSpace.page,
      wrapBody: (body) => RealtimeStatusBanner(child: body),
      onRefresh: _refresh,
      pinFooter: true,
      appBarActions: [
        IconButton(
          key: const Key('review-refresh'),
          onPressed: _busy ? null : () => unawaited(_refresh()),
          icon: const Icon(Icons.refresh),
          tooltip: l.reviewRefresh,
        ),
      ],
      footer: [
        if (composing)
          BusyAction(
            key: const Key('review-submit'),
            label: _busy
                ? l.reviewSending
                : (editing ? l.reviewSave : l.reviewSubmit),
            busy: _busy,
            onPressed: () => unawaited(_submit(state)),
          )
        else if (phase == ReviewPhase.editable && mine != null)
          FilledButton(
            key: const Key('review-edit'),
            onPressed: _busy ? null : () => _startEditing(mine),
            child: Text(l.reviewEdit),
          ),
      ],
      children: [
        if (_message != null)
          InlineNotice(
            key: const Key('review-result'),
            message: _message!,
            tone: NoticeTone.success,
          ),
        if (_error != null)
          InlineNotice(
            key: const Key('review-error'),
            message: _error!,
            tone: NoticeTone.error,
          ),
        ReviewInteractionHeader(
          listing: listing,
          kind: state.kind,
          completed: state.completedAt == null
              ? null
              : cityTime(state.completedAt!),
        ),
        if (composing)
          ReviewComposer(
            key: const Key('review-form'),
            rating: _rating,
            availableTags: state.tags,
            selectedTags: _tags,
            controller: _textController,
            textMaxLength: ref.watch(reviewConfigProvider).textMaxLength,
            busy: _busy,
            onRatingChanged: (rating) => setState(() => _rating = rating),
            onTagChanged: (code, selected) => setState(() {
              if (selected) {
                _tags.add(code);
              } else {
                _tags.remove(code);
              }
            }),
          )
        else
          switch (phase) {
            ReviewPhase.waiting ||
            ReviewPhase.editable => _waiting(state, l, cityTime),
            ReviewPhase.revealed => _publicationNotice(state, l),
            _ => InlineNotice(
              key: const Key('review-unavailable'),
              message: reviewUnavailableText(l, state, cityTime: cityTime),
              leadingIcon: Icons.block_outlined,
            ),
          },
        if (composing || state.oneWay)
          InlineNotice(
            key: const Key('review-intro'),
            message: intro,
            tone: composing && !state.oneWay
                ? NoticeTone.warning
                : NoticeTone.information,
            leadingIcon: composing && !state.oneWay
                ? Icons.schedule
                : Icons.info_outline,
            liveRegion: false,
          ),
        if (mine != null && !mine.hidden && !composing)
          ReviewView(
            key: const Key('review-mine'),
            title: l.reviewOwnTitle,
            ownDraft: true,
            review: mine,
            cityTime: cityTime,
          ),
        if (reviewTheirs(state) case final theirs?
            when phase == ReviewPhase.revealed) ...[
          ReviewView(
            key: const Key('review-theirs'),
            title: l.reviewTheirsTitle,
            review: theirs,
            cityTime: cityTime,
            showOwner: true,
            reportable: true,
          ),
          if (state.canReply) _replyForm(l, state),
        ],
      ],
    );
  }

  Widget _waiting(
    ReviewStateOutput state,
    AppLocalizations l,
    String Function(DateTime instant) cityTime,
  ) {
    final closesAt = state.windowClosesAt;
    return InlineNotice(
      key: const Key('review-waiting'),
      leadingIcon: Icons.schedule,
      tone: NoticeTone.warning,
      message: closesAt == null
          ? l.reviewWaiting
          : l.reviewWaitingUntil(cityTime(closesAt)),
    );
  }

  Widget _publicationNotice(ReviewStateOutput state, AppLocalizations l) =>
      InlineNotice(
        key: const Key('review-revealed'),
        leadingIcon: Icons.visibility_outlined,
        tone: NoticeTone.success,
        message: reviewTheirs(state) == null
            ? l.reviewPublishedOwn
            : l.reviewRevealed,
      );

  Widget _replyForm(AppLocalizations l, ReviewStateOutput state) {
    final config = ref.watch(reviewConfigProvider);
    return FormSection(
      key: const Key('review-reply-form'),
      title: l.reviewReplyTitle,
      description: l.reviewReplyHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: [
          TextField(
            key: const Key('review-reply-text'),
            controller: _replyController,
            maxLength: config.textMaxLength,
            maxLines: 3,
            readOnly: _busy,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(labelText: l.reviewReplyLabel),
          ),
          BusyAction(
            key: const Key('review-reply-submit'),
            busy: _busy,
            label: _busy ? l.reviewSending : l.reviewReplyAction,
            onPressed: () => unawaited(_reply(state)),
          ),
        ],
      ),
    );
  }
}
