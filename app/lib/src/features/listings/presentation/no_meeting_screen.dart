import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../application/listings.dart';
import '../application/meeting.dart';
import '../application/no_meeting.dart';

/// Route of the no-meeting confirmation of [interactionId] of [listingId].
String noMeetingPath(String listingId, String interactionId) =>
    '/listings/$listingId/interactions/$interactionId/no-meeting';

/// Entry point to the mutual confirmation of an interaction that may be
/// completed without a meeting; nothing for other kinds and states.
class NoMeetingSummary extends StatelessWidget {
  const NoMeetingSummary({required this.item, required this.kind, super.key});

  final InteractionOutput item;

  /// Kind of the listing the interaction belongs to.
  final String kind;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (!noMeetingAvailable(kind, item)) return const SizedBox.shrink();
    return Card(
      key: Key('no-meeting-${item.id}'),
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.handshake_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.noMeetingTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(l.noMeetingBothConfirm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('no-meeting-open-${item.id}'),
                onPressed: () =>
                    context.push(noMeetingPath(item.listingId, item.id)),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(l.noMeetingOpen),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mutual confirmation of one interaction without a meeting: the current
/// user's consent, the consent of the other participant and the result.
///
/// The state is read from the server on every opening and refresh, so a
/// confirmation made on another device is recovered. The consent keeps its
/// `Idempotency-Key` for the lifetime of the screen, so a repeat after a
/// network failure is applied once.
class NoMeetingScreen extends ConsumerStatefulWidget {
  const NoMeetingScreen({
    required this.listingId,
    required this.interactionId,
    super.key,
  });

  final String listingId;
  final String interactionId;

  @override
  ConsumerState<NoMeetingScreen> createState() => _NoMeetingScreenState();
}

class _NoMeetingScreenState extends ConsumerState<NoMeetingScreen>
    with WidgetsBindingObserver {
  bool _busy = false;
  String? _error;
  String? _idempotencyKey;

  (String, String) get _ids => (widget.listingId, widget.interactionId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_reload());
  }

  Future<void> _reload() async {
    final provider = noMeetingStateProvider(_ids);
    ref.invalidate(provider);
    try {
      final state = await ref.read(provider.future);
      // Completion made on another device also changes the interaction lists.
      if (!mounted) return;
      if (state.completed) refreshInteractionLists(ref);
    } on Object {
      // The provider state carries the failure; the screen shows it.
    }
  }

  /// Reloads the state and the listing after either of them failed to load.
  Future<void> _retry() async {
    final state = noMeetingStateProvider(_ids);
    final listing = listingProvider(widget.listingId);
    ref
      ..invalidate(state)
      ..invalidate(listing);
    try {
      await Future.wait([ref.read(state.future), ref.read(listing.future)]);
    } on Object {
      // The provider states carry the failure; the screen shows it.
    }
  }

  Future<void> _refresh() async {
    await _reload();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final l = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    final idempotencyKey = _idempotencyKey ??= const Uuid().v7();
    try {
      await ref
          .read(noMeetingStateProvider(_ids).notifier)
          .confirm(idempotencyKey: idempotencyKey);
      if (!mounted) return;
      ref.invalidate(meetingInteractionProvider(_ids));
      refreshInteractionLists(ref);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = noMeetingFailureMessage(l, error));
        if (noMeetingIsUnavailable(error)) unawaited(_reload());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    ref.listen<bool>(networkStatusProvider, (previous, next) {
      if (previous == false && next) unawaited(_reload());
    });
    final state = ref.watch(noMeetingStateProvider(_ids));
    final listing = ref.watch(listingProvider(widget.listingId));
    return switch ((state, listing)) {
      (AsyncData(value: final data), AsyncData(value: final listing)) =>
        _content(data, listing),
      (AsyncError(:final error), _) ||
      (_, AsyncError(:final error)) => FlowScaffold(
        title: l.noMeetingTitle,
        footer: [OutlinedButton(onPressed: _retry, child: Text(l.errorRetry))],
        children: [
          InlineNotice(
            key: const Key('no-meeting-load-error'),
            message: noMeetingFailureMessage(l, error),
            tone: NoticeTone.error,
          ),
        ],
      ),
      _ => FlowScaffold(
        title: l.noMeetingTitle,
        children: const [Center(child: CircularProgressIndicator())],
      ),
    };
  }

  Widget _content(NoMeetingOutput state, ListingOutput listing) {
    final l = context.l10n;
    final me = ref.watch(myProfileProvider).value?.id;
    final cities = ref.watch(citiesProvider).value;
    final city =
        cities?.where((city) => city.id == listing.cityId).firstOrNull?.name ??
        listing.cityTimezone;
    final mine = state.confirmations
        .where((item) => item.participantId == me)
        .firstOrNull;
    final other = state.confirmations
        .where((item) => item.participantId != me)
        .firstOrNull;
    final completed = state.completed;
    return FlowScaffold(
      title: l.noMeetingTitle,
      icon: Icons.handshake_outlined,
      pinFooter: true,
      onRefresh: _refresh,
      footer: [
        if (!completed && state.confirmedByMe)
          OutlinedButton.icon(
            key: const Key('no-meeting-refresh'),
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: Text(l.noMeetingRefresh),
          )
        else if (!completed)
          BusyAction(
            key: const Key('no-meeting-confirm'),
            onPressed: _confirm,
            busy: _busy,
            label: l.noMeetingConfirm,
          ),
      ],
      children: [
        FormSection(
          title: listing.title,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CampusSpace.sm,
            children: [
              Text(l.noMeetingIntro),
              if (state.agreedAt case final agreedAt?)
                Text(
                  l.noMeetingAgreedAt(
                    _time(l, agreedAt, listing.cityTimezone, city),
                  ),
                  key: const Key('no-meeting-agreed-at'),
                ),
            ],
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: CampusSpace.page,
            child: Column(
              children: [
                _consent(
                  key: const Key('no-meeting-your-consent'),
                  label: l.noMeetingYourConsent,
                  confirmedAt: mine?.confirmedAt,
                  timezone: listing.cityTimezone,
                  city: city,
                ),
                const Divider(),
                _consent(
                  key: const Key('no-meeting-other-consent'),
                  label: l.noMeetingOtherConsent,
                  confirmedAt: other?.confirmedAt,
                  timezone: listing.cityTimezone,
                  city: city,
                ),
              ],
            ),
          ),
        ),
        if (_error != null)
          InlineNotice(
            message: _error!,
            tone: NoticeTone.error,
            key: const Key('no-meeting-error'),
          ),
        if (completed) ...[
          InlineNotice(
            message: l.noMeetingCompletedStatus,
            tone: NoticeTone.success,
            key: const Key('no-meeting-completed'),
          ),
          if (state.completedAt case final completedAt?)
            Text(
              l.noMeetingCompletedAt(
                _time(l, completedAt, listing.cityTimezone, city),
              ),
              key: const Key('no-meeting-completed-at'),
            ),
        ] else if (state.confirmedByMe)
          InlineNotice(
            message: l.noMeetingWaiting,
            tone: NoticeTone.warning,
            key: const Key('no-meeting-waiting'),
          ),
      ],
    );
  }

  Widget _consent({
    required Key key,
    required String label,
    required DateTime? confirmedAt,
    required String timezone,
    required String city,
  }) {
    final l = context.l10n;
    return TimelineEntry(
      key: key,
      title: label,
      icon: confirmedAt == null
          ? Icons.schedule_outlined
          : Icons.check_circle_outline,
      detail: confirmedAt == null
          ? l.noMeetingNotConfirmed
          : l.noMeetingConfirmedAt(_time(l, confirmedAt, timezone, city)),
    );
  }

  String _time(
    AppLocalizations l,
    DateTime instant,
    String timezone,
    String city,
  ) => formatCityTime(
    instant,
    timezone: timezone,
    city: city,
    l10n: l,
    includeDate: true,
    alwaysShowZone: true,
  );
}
