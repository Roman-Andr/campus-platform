import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/qr_summary.dart';
import '../application/listings.dart';
import '../application/meeting.dart';
import '../domain/reservation.dart';
import '../domain/skills.dart';
import 'cancellation.dart';
import 'lesson_widgets.dart';
import 'loan_widgets.dart';
import 'no_meeting_screen.dart';

/// Route of the meeting of interaction [interactionId] of listing [listingId].
String meetingPath(String listingId, String interactionId) =>
    '/listings/$listingId/interactions/$interactionId/meeting';

String _meetingTime(
  AppLocalizations l,
  DateTime instant,
  String timezone,
  String city, {
  bool alwaysShowZone = false,
}) => formatCityTime(
  instant,
  timezone: timezone,
  city: city,
  l10n: l,
  includeDate: true,
  alwaysShowZone: alwaysShowZone,
);

/// The effective meeting and the pending proposal of an accepted
/// interaction, with a way to open its screen.
class MeetingSummary extends ConsumerWidget {
  const MeetingSummary({
    required this.item,
    required this.timezone,
    this.city,
    this.showOpen = true,
    super.key,
  });

  final InteractionOutput item;
  final String timezone;

  /// City name for the time zone note; the zone itself is a fallback.
  final String? city;
  final bool showOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (item.status != InteractionStatus.accepted) {
      return const SizedBox.shrink();
    }
    final meeting = meetingOf(item);
    final me = ref.watch(myProfileProvider).value?.id;
    final mine = meeting != null && meetingProposalIsMine(meeting, me);
    final proposal = meeting != null && meetingHasProposal(meeting);
    final scheduledAt = meeting?.scheduledAt;
    final proposedAt = meeting?.proposedAt;
    final location = meeting?.location;
    final online = meeting?.online ?? false;
    final proposedLocation = meeting?.proposedLocation;
    final cityLabel = city ?? timezone;
    return Card(
      key: Key('meeting-${item.id}'),
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showOpen)
              Row(
                children: [
                  Icon(
                    Icons.event_outlined,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l.meetingTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
              ),
            if (scheduledAt != null) ...[
              Text(l.meetingCurrent),
              Text(
                _meetingTime(
                  l,
                  scheduledAt,
                  timezone,
                  cityLabel,
                  alwaysShowZone: !showOpen,
                ),
              ),
              if (location != null)
                Text(l.meetingPlace(location))
              else if (online)
                Text(l.meetingOnline),
            ] else if (!proposal)
              Text(l.meetingNotScheduled),
            if (proposal) ...[
              Text(
                mine ? l.meetingYourProposal : l.meetingNewProposal,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(
                _meetingTime(
                  l,
                  proposedAt!,
                  timezone,
                  cityLabel,
                  alwaysShowZone: !showOpen,
                ),
              ),
              if (proposedLocation != null)
                Text(l.meetingPlace(proposedLocation))
              else if (online)
                Text(l.meetingOnline),
              if (showOpen)
                Text(
                  mine ? l.meetingAwaitingAnswer : l.meetingAwaitingYourAnswer,
                  key: Key('meeting-awaiting-${item.id}'),
                )
              else
                InlineNotice(
                  message: mine
                      ? l.meetingAwaitingAnswer
                      : l.meetingAwaitingYourAnswer,
                  tone: NoticeTone.warning,
                  key: Key('meeting-awaiting-${item.id}'),
                ),
            ],
            // An accepted item reservation runs on its own deadline until a
            // meeting is scheduled; the meeting then extends it.
            if (item.reservationDueAt != null) ...[
              const Divider(),
              if (scheduledAt != null)
                Text(
                  l.reservationUntilMeeting(
                    _meetingTime(
                      l,
                      scheduledAt,
                      timezone,
                      cityLabel,
                      alwaysShowZone: !showOpen,
                    ),
                  ),
                  key: Key('reservation-until-${item.id}'),
                )
              else ...[
                _ReservationCountdown(
                  item: item,
                  key: Key('reservation-left-${item.id}'),
                ),
                Text(
                  l.reservationMeetingHint,
                  key: Key('reservation-hint-${item.id}'),
                ),
              ],
            ],
            if (showOpen)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key('meeting-open-${item.id}'),
                  onPressed: () =>
                      context.push(meetingPath(item.listingId, item.id)),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(l.meetingOpen),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The remaining hold time, updated once a minute. When the deadline passes,
/// the authoritative interaction is fetched again, so a server-side release
/// replaces the ended hold with its final status and reason.
class _ReservationCountdown extends ConsumerStatefulWidget {
  const _ReservationCountdown({required this.item, super.key});

  final InteractionOutput item;

  @override
  ConsumerState<_ReservationCountdown> createState() =>
      _ReservationCountdownState();
}

class _ReservationCountdownState extends ConsumerState<_ReservationCountdown>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didUpdateWidget(_ReservationCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.reservationDueAt != widget.item.reservationDueAt) {
      _expired = false;
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A background app may miss or delay timers; on return the remaining time
    // is measured again and an expired hold triggers the refresh.
    if (state == AppLifecycleState.resumed) {
      _tick();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    final now = clock.now();
    final left = reservationLeft(widget.item, now: now);
    if (left <= Duration.zero) {
      _expire();
      return;
    }
    final nextMinute = Duration(
      seconds: 60 - now.second,
      milliseconds: -now.millisecond,
      microseconds: -now.microsecond,
    );
    _timer = Timer(nextMinute < left ? nextMinute : left, _tick);
  }

  void _tick() {
    if (!mounted) return;
    setState(() {});
    _schedule();
  }

  void _expire() {
    _timer?.cancel();
    if (_expired) return;
    _expired = true;
    // The providers cannot be changed while the tree is building; the frame
    // that shows the ended hold also starts the authoritative refresh.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      refreshListings(ref);
      ref.invalidate(
        meetingInteractionProvider((widget.item.listingId, widget.item.id)),
      );
    });
  }

  @override
  Widget build(BuildContext context) =>
      Text(reservationTimeLeft(context.l10n, reservationLeft(widget.item)));
}

/// The meeting of one interaction: confirms a proposal, reschedules it and
/// lets the participant withdraw the interaction.
class MeetingScreen extends ConsumerStatefulWidget {
  const MeetingScreen({
    required this.listingId,
    required this.interactionId,
    super.key,
  });

  final String listingId;
  final String interactionId;

  @override
  ConsumerState<MeetingScreen> createState() => _MeetingScreenState();
}

enum _MeetingAction { accept, propose, cancel }

class _MeetingScreenState extends ConsumerState<MeetingScreen> {
  _MeetingAction? _pendingAction;
  bool get _busy => _pendingAction != null;
  bool _editing = false;
  String? _error;

  (String, String) get _ids => (widget.listingId, widget.interactionId);

  Future<void> _reload() async {
    final provider = meetingInteractionProvider(_ids);
    ref.invalidate(provider);
    refreshListings(ref);
    try {
      await ref.read(provider.future);
    } on Object {
      // The provider state carries the failure; the screen shows it.
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _accept(MeetingOutput meeting) async {
    if (_busy || !ref.read(networkStatusProvider)) return;
    final l = context.l10n;
    setState(() {
      _pendingAction = _MeetingAction.accept;
      _error = null;
    });
    try {
      await ref
          .read(campusApiProvider)
          .listings
          .acceptMeeting(
            listingId: widget.listingId,
            interactionId: widget.interactionId,
            body: MeetingAcceptInput(version: meeting.version),
          );
      await _reload();
      _showMessage(l.meetingConfirmed);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = meetingFailureMessage(l, error));
        if (meetingIsStale(error)) await _reload();
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  Future<void> _propose(DateTime time, String location) async {
    if (_busy || !ref.read(networkStatusProvider)) return;
    final l = context.l10n;
    setState(() {
      _pendingAction = _MeetingAction.propose;
      _error = null;
    });
    try {
      await ref
          .read(campusApiProvider)
          .listings
          .proposeMeeting(
            listingId: widget.listingId,
            interactionId: widget.interactionId,
            body: MeetingProposalInput(time: time, location: location),
          );
      if (!mounted) return;
      setState(() => _editing = false);
      await _reload();
      _showMessage(l.meetingProposalSent);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = meetingFailureMessage(l, error));
        if (meetingIsStale(error)) await _reload();
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  Future<void> _cancelInteraction(String subject) async {
    if (_busy || !ref.read(networkStatusProvider)) return;
    final l = context.l10n;
    setState(() {
      _pendingAction = _MeetingAction.cancel;
      _error = null;
    });
    try {
      final preview = await loadInteractionCancellationPreview(
        ref,
        listingId: widget.listingId,
        interactionId: widget.interactionId,
      );
      if (!mounted) return;
      if (!preview.allowed) {
        setState(() => _error = l.listingTransitionConflict);
        return;
      }
      final reason = await showInteractionCancellationDialog(
        context,
        preview: preview,
        title: l.meetingCancelTitle,
        subject: subject,
        description: l.meetingCancelBody,
        keepLabel: l.meetingCancelKeep,
        confirmLabel: l.meetingCancelConfirm,
      );
      if (reason == null || !mounted || !ref.read(networkStatusProvider)) {
        return;
      }
      await ref
          .read(campusApiProvider)
          .listings
          .transitionInteraction(
            listingId: widget.listingId,
            interactionId: widget.interactionId,
            body: TransitionInput(
              status: InteractionStatus.cancelled,
              reason: reason.isEmpty ? null : reason,
            ),
          );
      if (!mounted) return;
      refreshListings(ref);
      context.pop();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = meetingFailureMessage(l, error));
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final interaction = ref.watch(meetingInteractionProvider(_ids));
    final listing = ref.watch(listingProvider(widget.listingId));
    final cities = ref.watch(citiesProvider).value;
    // Counterproposals for pending lessons share the meeting notification.
    if (interaction.value case final item?
        when interaction.hasValue &&
            !interaction.hasError &&
            listing.hasValue &&
            !listing.hasError &&
            item.status == InteractionStatus.pending &&
            listing.value?.kind == skillKind) {
      final skill = listing.value!;
      return FlowScaffold(
        title: skill.title,
        footer: [
          OutlinedButton(
            onPressed: () {
              ref.invalidate(listingProvider(widget.listingId));
              unawaited(_reload());
            },
            child: Text(l.errorRetry),
          ),
        ],
        children: [
          LessonOptionsCard(
            item: item,
            listing: skill,
            onChanged: () => ref.invalidate(meetingInteractionProvider(_ids)),
          ),
        ],
      );
    }
    return switch ((interaction, listing)) {
      (AsyncData(value: final item), AsyncData(value: final listing)) =>
        _content(item, listing, cities),
      (AsyncError(:final error), _) ||
      (_, AsyncError(:final error)) => FlowScaffold(
        title: l.meetingTitle,
        children: [
          InlineNotice(
            key: const Key('meeting-load-error'),
            message: error is MeetingUnavailable
                ? l.meetingUnavailable
                : meetingFailureMessage(l, error),
            tone: NoticeTone.error,
          ),
        ],
      ),
      _ => FlowScaffold(
        title: l.meetingTitle,
        children: const [Center(child: CircularProgressIndicator())],
      ),
    };
  }

  Widget _content(
    InteractionOutput item,
    ListingOutput listing,
    List<CityOut>? cities,
  ) {
    final l = context.l10n;
    final meeting = meetingOf(item);
    final me = ref.watch(myProfileProvider).value?.id;
    final city =
        cities?.where((city) => city.id == listing.cityId).firstOrNull?.name ??
        listing.cityTimezone;
    if (item.status != InteractionStatus.accepted) {
      return FlowScaffold(
        title: l.meetingTitle,
        children: [
          InlineNotice(
            message: l.meetingStateConflict,
            tone: NoticeTone.warning,
            key: const Key('meeting-state'),
          ),
        ],
      );
    }
    final online = ref.watch(networkStatusProvider);
    final proposal = meeting != null && meetingHasProposal(meeting);
    final mine = meeting != null && meetingProposalIsMine(meeting, me);
    final textTheme = Theme.of(context).textTheme;
    return FlowScaffold(
      title: _editing ? l.meetingFormTitle : l.meetingTitle,
      titleStyle: _editing ? textTheme.titleLarge : null,
      icon: _editing ? null : Icons.event_outlined,
      pinFooter: true,
      footer: [
        if (!_editing) ...[
          if (meeting != null && proposal && !mine)
            BusyAction(
              key: const Key('meeting-accept'),
              onPressed: _busy || !online ? null : () => _accept(meeting),
              busy: _pendingAction == _MeetingAction.accept,
              label: l.meetingAccept,
            ),
          if (meeting != null && proposal)
            TextButton(
              key: const Key('meeting-change'),
              onPressed: _busy || !online
                  ? null
                  : () => setState(() => _editing = true),
              child: Text(l.meetingChangeProposal),
            )
          else
            FilledButton.icon(
              key: const Key('meeting-propose'),
              onPressed: _busy || !online
                  ? null
                  : () => setState(() => _editing = true),
              icon: const Icon(Icons.edit_calendar_outlined),
              label: Text(
                meeting?.scheduledAt == null
                    ? l.meetingSuggest
                    : l.meetingReschedule,
              ),
            ),
          if (item.participantId == me)
            TextButton(
              key: const Key('meeting-cancel'),
              onPressed: _busy || !online
                  ? null
                  : () => _cancelInteraction(listing.title),
              child: Text(l.meetingCancelInteraction),
            ),
        ],
      ],
      children: [
        if (_editing)
          InlineNotice(message: listing.title)
        else
          Text(listing.title, style: textTheme.titleLarge),
        if (_error != null)
          InlineNotice(
            message: _error!,
            tone: NoticeTone.error,
            key: const Key('meeting-error'),
          ),
        if (_editing)
          MeetingProposalForm(
            initialTime: meetingInitialTime(meeting),
            timezone: listing.cityTimezone,
            city: city,
            busy: _busy,
            onSubmit: _propose,
            onCancel: () => setState(() => _editing = false),
          ),
        MeetingSummary(
          item: item,
          timezone: listing.cityTimezone,
          city: city,
          showOpen: false,
        ),
        if (!_editing) ...[
          Column(
            children: [
              NoMeetingSummary(item: item, kind: listing.kind),
              QrConfirmationSummary(item: item, kind: listing.kind),
              LoanSummary(
                item: item,
                kind: listing.kind,
                timezone: listing.cityTimezone,
                city: city,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The proposal form: a time in the city zone, a place, and validation
/// against a time in the past.
class MeetingProposalForm extends StatefulWidget {
  const MeetingProposalForm({
    required this.initialTime,
    required this.timezone,
    required this.city,
    required this.onSubmit,
    required this.onCancel,
    this.busy = false,
    super.key,
  });

  final DateTime initialTime;
  final String timezone;
  final String city;
  final void Function(DateTime time, String location) onSubmit;
  final VoidCallback onCancel;
  final bool busy;

  @override
  State<MeetingProposalForm> createState() => _MeetingProposalFormState();
}

class _MeetingProposalFormState extends State<MeetingProposalForm> {
  late DateTime? _instant = widget.initialTime;
  late DateTime _wallTime = _initialWallTime();
  final _place = TextEditingController();
  String? _timeError;
  String? _placeError;

  tz.Location get _campus => cityLocation(widget.timezone);

  DateTime _initialWallTime() {
    final local = tz.TZDateTime.from(widget.initialTime, _campus);
    // UTC here stores calendar fields, including selections that have no
    // corresponding instant in the campus zone.
    return DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
      local.second,
      local.millisecond,
      local.microsecond,
    );
  }

  @override
  void dispose() {
    _place.dispose();
    super.dispose();
  }

  void _submit() {
    final instant = _instant;
    if (instant == null) return;
    final l = context.l10n;
    final timeError = meetingTimeError(l, instant);
    final placeError = meetingPlaceError(l, _place.text);
    setState(() {
      _timeError = timeError;
      _placeError = placeError;
    });
    if (timeError != null || placeError != null) return;
    widget.onSubmit(instant, _place.text.trim());
  }

  Future<void> _pickDate() async {
    final local = _wallTime;
    final now = tz.TZDateTime.from(clock.now(), _campus);
    final today = DateTime(now.year, now.month, now.day);
    final last = DateTime(now.year, now.month, now.day + 365);
    final current = DateTime(local.year, local.month, local.day);
    final date = await showDatePicker(
      context: context,
      currentDate: today,
      initialDate: current.isBefore(today)
          ? today
          : current.isAfter(last)
          ? last
          : current,
      firstDate: today,
      lastDate: last,
      helpText: '${context.l10n.meetingDateLabel} · ${widget.city}',
    );
    if (!mounted || date == null || date == current) return;
    _updateTime(
      date,
      TimeOfDay.fromDateTime(local),
      subminute: Duration(
        seconds: local.second,
        milliseconds: local.millisecond,
        microseconds: local.microsecond,
      ),
    );
  }

  Future<void> _pickTime() async {
    final local = _wallTime;
    final current = TimeOfDay.fromDateTime(local);
    final time = await showTimePicker(
      context: context,
      initialTime: current,
      helpText: '${context.l10n.meetingTimeLabel} · ${widget.city}',
    );
    if (!mounted || time == null || time == current) return;
    _updateTime(local, time);
  }

  void _updateTime(
    DateTime date,
    TimeOfDay time, {
    Duration subminute = Duration.zero,
  }) {
    final wallTime = DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).add(subminute);
    DateTime? instant;
    try {
      instant = cityTimeToUtc(
        timezone: widget.timezone,
        year: date.year,
        month: date.month,
        day: date.day,
        hour: time.hour,
        minute: time.minute,
      ).add(subminute);
    } on ArgumentError {
      // Keep the wall time editable when it falls in a daylight-saving gap.
    }
    setState(() {
      _wallTime = wallTime;
      _instant = instant;
      _timeError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final instant = _instant;
    final timeError = instant == null ? l.cityTimeDoesNotExist : _timeError;
    final offset = instant == null
        ? null
        : utcOffset(tz.TZDateTime.from(instant, _campus).timeZoneOffset);
    final enabled = !widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.md,
      children: [
        _MeetingField(
          label: l.meetingPlaceLabel,
          child: TextField(
            key: const Key('meeting-place'),
            controller: _place,
            enabled: enabled,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.place_outlined),
              errorText: _placeError,
              errorMaxLines: 3,
            ),
            onChanged: (_) {
              if (_placeError != null) setState(() => _placeError = null);
            },
          ),
        ),
        _MeetingField(
          label: l.meetingDateLabel,
          child: _MeetingPickerButton(
            key: const Key('meeting-date'),
            icon: Icons.calendar_today_outlined,
            value: DateFormat.yMMMd(l.localeName).format(_wallTime),
            onPressed: enabled ? _pickDate : null,
          ),
        ),
        _MeetingField(
          label: l.meetingTimeLabel,
          child: _MeetingPickerButton(
            key: const Key('meeting-time'),
            icon: Icons.schedule_outlined,
            value: DateFormat.Hm(l.localeName).format(_wallTime),
            onPressed: enabled ? _pickTime : null,
          ),
        ),
        if (timeError != null)
          InlineNotice(
            key: const Key('meeting-time-error'),
            message: timeError,
            tone: NoticeTone.error,
          ),
        _MeetingField(
          label: l.meetingCampusZone,
          child: InlineNotice(
            message: offset == null ? widget.city : '${widget.city} · $offset',
          ),
        ),
        Text(l.meetingProposalNextStep),
        BusyAction(
          key: const Key('meeting-send'),
          onPressed: instant == null ? null : _submit,
          busy: widget.busy,
          label: l.meetingSaveProposal,
        ),
        TextButton(
          key: const Key('meeting-form-cancel'),
          onPressed: enabled ? widget.onCancel : null,
          child: Text(l.meetingDismiss),
        ),
      ],
    );
  }
}

class _MeetingField extends StatelessWidget {
  const _MeetingField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.xs,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        child,
      ],
    ),
  );
}

class _MeetingPickerButton extends StatelessWidget {
  const _MeetingPickerButton({
    required this.icon,
    required this.value,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final String value;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    ),
    child: Row(
      children: [
        Icon(icon),
        const SizedBox(width: CampusSpace.sm),
        Expanded(child: Text(value)),
        const Icon(Icons.expand_more),
      ],
    ),
  );
}
