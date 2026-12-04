import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/components/layout.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/metadata.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/realtime/realtime_status_view.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/confirmation_privacy.dart';
import '../../qr/presentation/confirmation_surface.dart';
import '../../qr/presentation/meeting_qr_code.dart';
import '../../qr/presentation/qr_camera.dart';
import '../application/attendance.dart';
import '../application/attendance_config.dart';
import '../application/listings.dart';
import '../domain/attendance.dart';
import '../domain/event.dart' show rideKind, usesEventSignup;
import 'event_screen.dart' show EventSummary;
import 'listings_screens.dart' show listingFailureMessage;

/// Attendance of one event.
///
/// The role decides the screen: the author controls the mode, shows a
/// rotating code or scans participants and manages their marks; a
/// participant marks themselves or shows a personal code.
class EventAttendanceScreen extends ConsumerStatefulWidget {
  const EventAttendanceScreen({required this.id, super.key});

  final String id;

  @override
  ConsumerState<EventAttendanceScreen> createState() =>
      _EventAttendanceScreenState();
}

class _EventAttendanceScreenState extends ConsumerState<EventAttendanceScreen>
    with WidgetsBindingObserver {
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
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(listingProvider(widget.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final listing = ref.watch(listingProvider(widget.id));
    return listing.when(
      loading: () => ConfirmationFlowScaffold(
        title: l.attendanceTitle,
        children: const [Center(child: CircularProgressIndicator())],
      ),
      error: (error, _) => ConfirmationFlowScaffold(
        title: l.attendanceTitle,
        children: [
          _FailureView(
            message: listingFailureMessage(l, error),
            onRetry: () => ref.invalidate(listingProvider(widget.id)),
          ),
        ],
      ),
      data: (item) {
        if (!usesEventSignup(item.kind)) {
          return ConfirmationFlowScaffold(
            title: l.attendanceTitle,
            children: [InlineNotice(message: l.attendanceUnavailable)],
          );
        }
        final user = profile.value;
        if (user == null) {
          return ConfirmationFlowScaffold(
            title: l.attendanceTitle,
            children: [
              if (profile.hasError)
                _FailureView(
                  message: l.attendanceForbidden,
                  onRetry: () => ref.invalidate(myProfileProvider),
                )
              else
                const Center(child: CircularProgressIndicator()),
            ],
          );
        }
        if (item.authorId == user.id) {
          return OrganizerAttendanceScreen(item: item);
        }
        return ParticipantAttendanceScreen(item: item);
      },
    );
  }
}

/// The action of an event author: open the attendance controls.
class EventAttendanceOwnerAction extends StatelessWidget {
  const EventAttendanceOwnerAction({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('event-attendance-manage'),
        onPressed: () => context.push('/event/${item.id}/attendance'),
        icon: const Icon(Icons.qr_code_2),
        label: Text(l.attendanceManageAction),
      ),
    );
  }
}

/// The action of a participant: mark the attendance of the event.
class EventAttendanceParticipantAction extends StatelessWidget {
  const EventAttendanceParticipantAction({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('event-attendance-open'),
        onPressed: () => context.push('/event/${item.id}/attendance'),
        icon: const Icon(Icons.how_to_reg_outlined),
        label: Text(l.attendanceOpenAction),
      ),
    );
  }
}

/// The organiser's controls: the mode, the rotating codes and the mark list.
///
/// The list is reloaded from the server on every realtime wakeup and on the
/// reload of a reconnected channel, so another device and a missed
/// publication never leave it out of date.
class OrganizerAttendanceScreen extends ConsumerStatefulWidget {
  const OrganizerAttendanceScreen({required this.item, super.key});

  final ListingOutput item;

  @override
  ConsumerState<OrganizerAttendanceScreen> createState() =>
      _OrganizerAttendanceScreenState();
}

class _OrganizerAttendanceScreenState
    extends ConsumerState<OrganizerAttendanceScreen> {
  final _keys = MutationKeys();
  final _scanController = PrivateCodeController();
  final _codeSection = GlobalKey();
  bool _cameraOpen = false;
  String _search = '';
  Timer? _ticker;
  bool _busy = false;
  String? _error;
  String? _result;

  String get _listingId => widget.item.id;

  @override
  void initState() {
    super.initState();
    // Rebuilds once a second: the window phase changes with time and the
    // countdown of the rotating code shortens.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant OrganizerAttendanceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.status != widget.item.status ||
        oldWidget.item.eventStartsAt != widget.item.eventStartsAt ||
        oldWidget.item.eventEndsAt != widget.item.eventEndsAt ||
        listingAttendanceMode(oldWidget.item) !=
            listingAttendanceMode(widget.item)) {
      _cameraOpen = false;
      _scanController.clear();
      _result = null;
      _error = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _scanController.dispose();
    super.dispose();
  }

  String _cityTime(DateTime instant) =>
      attendanceCityTime(widget.item, context.l10n)(instant);

  String _failure(Object error) =>
      attendanceFailureMessage(context.l10n, error, cityTime: _cityTime);

  Future<void> _setMode(AttendanceMode mode) async {
    final current = ref.read(organizerAttendanceProvider(_listingId)).value;
    if (_busy || current == null || current.mode == mode) return;
    final intent = 'mode:${mode.toJson()}';
    setState(() {
      _cameraOpen = false;
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      await ref
          .read(organizerAttendanceProvider(_listingId).notifier)
          .setMode(mode, idempotencyKey: _keys.of(intent));
      _keys.done(intent);
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan([String? scanned]) async {
    final l = context.l10n;
    final code = (scanned ?? _scanController.text).trim();
    if (_busy) return;
    if (code.isEmpty) {
      setState(() => _error = l.attendanceCodeRequired);
      return;
    }
    final intent = 'scan:$code';
    setState(() {
      if (scanned != null) _scanController.text = code;
      _cameraOpen = false;
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final output = await ref
          .read(organizerAttendanceProvider(_listingId).notifier)
          .scan(code, idempotencyKey: _keys.of(intent));
      _keys.done(intent);
      if (!mounted) return;
      setState(() {
        _scanController.clear();
        _result = output.result == AttendanceOutputResult.alreadyMarked
            ? l.attendanceScanAlreadyMarked(output.participantName)
            : l.attendanceScanMarked(output.participantName);
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(AttendanceItemOutput item) async {
    if (_busy) return;
    final intent = 'remove:${item.id}';
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      await ref
          .read(organizerAttendanceProvider(_listingId).notifier)
          .remove(item.participantId, idempotencyKey: _keys.of(intent));
      _keys.done(intent);
      if (mounted) {
        setState(() => _result = context.l10n.attendanceRemovedDone);
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final config = ref.watch(attendanceConfigProvider);
    final online = ref.watch(networkStatusProvider);
    final window = attendanceWindow(
      widget.item,
      opensBefore: config.opensBefore,
    );
    final cancelled = widget.item.status == ListingStatus.cancelled;
    final phase = window == null
        ? AttendancePhase.after
        : attendancePhase(window, clock.now());
    final state = ref.watch(organizerAttendanceProvider(_listingId));
    final mode = state.value?.mode;
    return ConfirmationFlowScaffold(
      title: widget.item.kind == rideKind
          ? l.rideAttendanceTitle
          : l.attendanceTitle,
      wrapBody: (body) => RealtimeStatusBanner(child: body),
      footer: [
        if (!cancelled &&
            phase == AttendancePhase.open &&
            (attendanceIsSelf(mode) || attendanceIsScan(mode)))
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () {
                    if (attendanceIsScan(mode)) {
                      setState(() => _cameraOpen = true);
                    }
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_codeSection.currentContext case final context?) {
                        unawaited(Scrollable.ensureVisible(context));
                      }
                    });
                  },
            icon: Icon(
              attendanceIsSelf(mode) ? Icons.qr_code_2 : Icons.qr_code_scanner,
            ),
            label: Text(
              attendanceIsSelf(mode)
                  ? l.attendanceShowQr
                  : l.attendanceScanCamera,
            ),
          ),
      ],
      children: [
        _AttendanceContext(listing: widget.item, organizer: true),
        if (cancelled)
          InlineNotice(
            message: l.attendanceUnavailable,
            tone: NoticeTone.warning,
          )
        else if (window != null)
          _WindowNotice(phase: phase, window: window, cityTime: _cityTime),
        if (!online)
          InlineNotice(
            message: l.attendanceOnlineRequired,
            tone: NoticeTone.warning,
          ),
        if (_result case final result?)
          InlineNotice(
            key: const Key('attendance-result'),
            message: result,
            tone: NoticeTone.success,
          ),
        if (_error case final error?)
          InlineNotice(
            key: const Key('attendance-error'),
            message: error,
            tone: NoticeTone.error,
          ),
        ...state.when(
          loading: () => [const Center(child: CircularProgressIndicator())],
          error: (error, _) => [
            _FailureView(
              message: _failure(error),
              onRetry: () =>
                  ref.invalidate(organizerAttendanceProvider(_listingId)),
            ),
          ],
          data: (list) {
            final items = attendanceSortedItems(list.items).where(
              (item) => item.participantName.toLowerCase().contains(_search),
            );
            return [
              ConfirmationSurface(
                highlight: true,
                children: [
                  Text(
                    l.attendanceListCount(list.markedCount),
                    key: const Key('attendance-marked-count'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SectionHeading(
                    title: l.attendanceListTitle,
                    action: TextButton(
                      key: const Key('attendance-refresh'),
                      onPressed: () async {
                        ref.invalidate(listingProvider(_listingId));
                        await ref
                            .read(
                              organizerAttendanceProvider(_listingId).notifier,
                            )
                            .sync();
                      },
                      child: Text(l.attendanceRefreshList),
                    ),
                  ),
                  if (list.items.isNotEmpty)
                    TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        labelText: l.attendanceFindParticipant,
                      ),
                      onChanged: (value) =>
                          setState(() => _search = value.trim().toLowerCase()),
                    ),
                  if (items.isEmpty)
                    Text(
                      list.items.isEmpty
                          ? l.attendanceListEmpty
                          : l.attendanceNoMatches,
                    ),
                  for (final item in items)
                    _MarkTile(
                      item: item,
                      cityTime: _cityTime,
                      busy: _busy || cancelled,
                      onRemove: () => _remove(item),
                    ),
                ],
              ),
              if (!cancelled)
                ConfirmationSurface(
                  children: [
                    Text(
                      l.attendanceModeTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Wrap(
                      spacing: CampusSpace.sm,
                      runSpacing: CampusSpace.xs,
                      children: [
                        ChoiceChip(
                          key: const Key('attendance-mode-self'),
                          label: Text(l.attendanceModeSelf),
                          selected: attendanceIsSelf(list.mode),
                          onSelected: _busy
                              ? null
                              : (_) => _setMode(AttendanceMode.self),
                        ),
                        ChoiceChip(
                          key: const Key('attendance-mode-scan'),
                          label: Text(l.attendanceModeScan),
                          selected: attendanceIsScan(list.mode),
                          onSelected: _busy
                              ? null
                              : (_) => _setMode(AttendanceMode.scan),
                        ),
                      ],
                    ),
                    Text(
                      attendanceIsScan(list.mode)
                          ? l.attendanceModeScanHint
                          : l.attendanceModeSelfHint,
                      key: const Key('attendance-mode-hint'),
                    ),
                  ],
                ),
              if (!cancelled && phase == AttendancePhase.open)
                if (attendanceIsSelf(list.mode))
                  _AttendanceCodeCard(
                    key: _codeSection,
                    listingId: _listingId,
                    organizer: true,
                    onFailureMessage: _failure,
                  )
                else if (attendanceIsScan(list.mode))
                  _AttendanceScanInput(
                    key: _codeSection,
                    controller: _scanController,
                    busy: _busy,
                    cameraOpen: _cameraOpen,
                    onToggleCamera: () =>
                        setState(() => _cameraOpen = !_cameraOpen),
                    onDetect: (code) {
                      if (_cameraOpen) unawaited(_scan(code));
                    },
                    onSubmit: () => unawaited(_scan()),
                    hint: l.attendanceScanHint,
                    label: l.attendanceParticipantCodeLabel,
                    submit: l.attendanceSubmitScan,
                    inputKey: const Key('attendance-scan-code'),
                    submitKey: const Key('attendance-scan-submit'),
                  ),
            ];
          },
        ),
      ],
    );
  }
}

/// The participant's part: mark themselves with the organiser's code or show
/// the personal code that the organiser scans.
class ParticipantAttendanceScreen extends ConsumerStatefulWidget {
  const ParticipantAttendanceScreen({required this.item, super.key});

  final ListingOutput item;

  @override
  ConsumerState<ParticipantAttendanceScreen> createState() =>
      _ParticipantAttendanceScreenState();
}

class _ParticipantAttendanceScreenState
    extends ConsumerState<ParticipantAttendanceScreen> {
  final _keys = MutationKeys();
  final _codeController = PrivateCodeController();
  bool _cameraOpen = false;
  Timer? _ticker;
  bool _busy = false;
  String? _error;
  String? _result;

  String get _listingId => widget.item.id;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant ParticipantAttendanceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.status != widget.item.status ||
        oldWidget.item.eventStartsAt != widget.item.eventStartsAt ||
        oldWidget.item.eventEndsAt != widget.item.eventEndsAt ||
        listingAttendanceMode(oldWidget.item) !=
            listingAttendanceMode(widget.item)) {
      _cameraOpen = false;
      _codeController.clear();
      _result = null;
      _error = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  String _cityTime(DateTime instant) =>
      attendanceCityTime(widget.item, context.l10n)(instant);

  String _failure(Object error) =>
      attendanceFailureMessage(context.l10n, error, cityTime: _cityTime);

  Future<void> _markSelf([String? scanned]) async {
    final l = context.l10n;
    final code = (scanned ?? _codeController.text).trim();
    if (_busy) return;
    if (code.isEmpty) {
      setState(() => _error = l.attendanceCodeRequired);
      return;
    }
    // The same code keeps the same key while the user repeats the attempt,
    // so a repeat after a dropped connection is applied once by the server.
    final intent = 'self:$code';
    setState(() {
      if (scanned != null) _codeController.text = code;
      _cameraOpen = false;
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final output = await ref
          .read(campusApiProvider)
          .eventAttendance
          .checkInEvent(
            listingId: _listingId,
            body: AttendanceCodeInput(code: code),
            options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
          );
      _keys.done(intent);
      if (!mounted) return;
      setState(() {
        _codeController.clear();
        _result = output.result == AttendanceOutputResult.alreadyMarked
            ? l.attendanceSelfAlreadyMarked
            : l.attendanceSelfMarked;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final config = ref.watch(attendanceConfigProvider);
    final online = ref.watch(networkStatusProvider);
    final window = attendanceWindow(
      widget.item,
      opensBefore: config.opensBefore,
    );
    final cancelled = widget.item.status == ListingStatus.cancelled;
    final phase = window == null
        ? AttendancePhase.after
        : attendancePhase(window, clock.now());
    final mode = listingAttendanceMode(widget.item);
    return ConfirmationFlowScaffold(
      title: widget.item.kind == rideKind
          ? l.rideAttendanceTitle
          : l.attendanceTitle,
      footer: [
        OutlinedButton.icon(
          key: const Key('attendance-reload'),
          onPressed: () => ref.invalidate(listingProvider(_listingId)),
          icon: const Icon(Icons.refresh),
          label: Text(
            widget.item.kind == rideKind
                ? l.errorRetry
                : l.attendanceReloadEvent,
          ),
        ),
      ],
      children: [
        _AttendanceContext(listing: widget.item, organizer: false),
        if (cancelled)
          InlineNotice(
            message: l.attendanceUnavailable,
            tone: NoticeTone.warning,
          )
        else if (window != null)
          _WindowNotice(phase: phase, window: window, cityTime: _cityTime),
        if (!online)
          InlineNotice(
            message: l.attendanceOnlineRequired,
            tone: NoticeTone.warning,
          ),
        if (_result case final result?)
          InlineNotice(
            message: result,
            key: const Key('attendance-result'),
            tone: NoticeTone.success,
          ),
        if (_error case final error?)
          InlineNotice(
            message: error,
            key: const Key('attendance-error'),
            tone: NoticeTone.error,
          ),
        if (!cancelled && phase == AttendancePhase.open)
          if (attendanceIsSelf(mode))
            _AttendanceScanInput(
              controller: _codeController,
              busy: _busy,
              cameraOpen: _cameraOpen,
              onToggleCamera: () => setState(() => _cameraOpen = !_cameraOpen),
              onDetect: (code) {
                if (_cameraOpen) unawaited(_markSelf(code));
              },
              onSubmit: () => unawaited(_markSelf()),
              hint: l.attendanceSelfHint,
              label: l.attendanceOrganizerCodeLabel,
              submit: l.attendanceSubmitSelf,
              inputKey: const Key('attendance-self-code'),
              submitKey: const Key('attendance-self-submit'),
            )
          else if (attendanceIsScan(mode))
            _AttendanceCodeCard(
              listingId: _listingId,
              organizer: false,
              onFailureMessage: _failure,
            )
          else
            InlineNotice(
              message: l.attendanceModeMissing,
              key: const Key('attendance-mode-missing'),
            ),
      ],
    );
  }
}

class _AttendanceContext extends StatelessWidget {
  const _AttendanceContext({required this.listing, required this.organizer});

  final ListingOutput listing;
  final bool organizer;

  @override
  Widget build(BuildContext context) => ConfirmationContextCard(
    listing: listing,
    title: listing.title,
    step: organizer
        ? context.l10n.attendanceOrganizerRole
        : context.l10n.attendanceParticipantRole,
    details: EventSummary(listing: listing),
  );
}

class _AttendanceScanInput extends ConsumerStatefulWidget {
  const _AttendanceScanInput({
    required this.controller,
    required this.busy,
    required this.cameraOpen,
    required this.onToggleCamera,
    required this.onDetect,
    required this.onSubmit,
    required this.hint,
    required this.label,
    required this.submit,
    required this.inputKey,
    required this.submitKey,
    super.key,
  });

  final TextEditingController controller;
  final bool busy;
  final bool cameraOpen;
  final VoidCallback onToggleCamera;
  final ValueChanged<String> onDetect;
  final VoidCallback onSubmit;
  final String hint;
  final String label;
  final String submit;
  final Key inputKey;
  final Key submitKey;

  @override
  ConsumerState<_AttendanceScanInput> createState() =>
      _AttendanceScanInputState();
}

class _AttendanceScanInputState extends ConsumerState<_AttendanceScanInput> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ConfirmationSurface(
      children: [
        Text(widget.hint),
        if (widget.cameraOpen) ...[
          ConfirmationCameraFrame(
            child: ref.watch(qrCameraBuilderProvider)(context, widget.onDetect),
          ),
          OutlinedButton.icon(
            key: const Key('attendance-camera-toggle'),
            onPressed: widget.busy ? null : widget.onToggleCamera,
            icon: const Icon(Icons.keyboard_outlined),
            label: Text(l.attendanceManualCode),
          ),
        ] else ...[
          if (qrCameraSupported())
            FilledButton.icon(
              key: const Key('attendance-camera-toggle'),
              onPressed: widget.busy ? null : widget.onToggleCamera,
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(l.attendanceScanCamera),
            )
          else
            InlineNotice(message: l.qrScannerCameraUnsupported),
          PrivateConfirmation.input(
            focusNode: _focus,
            child: TextField(
              key: widget.inputKey,
              controller: widget.controller,
              focusNode: _focus,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 1024,
              decoration: InputDecoration(
                labelText: widget.label,
                counterText: '',
              ),
              onSubmitted: (_) => widget.onSubmit(),
            ),
          ),
          FilledButton.tonal(
            key: widget.submitKey,
            onPressed: widget.busy ? null : widget.onSubmit,
            child: Text(widget.submit),
          ),
        ],
      ],
    );
  }
}

/// The rotating code of the event: shown by the organiser or by a participant.
class _AttendanceCodeCard extends ConsumerWidget {
  const _AttendanceCodeCard({
    required this.listingId,
    required this.organizer,
    this.onFailureMessage,
    super.key,
  });

  final String listingId;
  final bool organizer;

  /// Overrides the message of a failed request; the organiser screen passes
  /// its own formatter, the participant screen its own.
  final String Function(Object error)? onFailureMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = attendanceCodeProvider((listingId, organizer));
    return ref
        .watch(provider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => _FailureView(
            message:
                onFailureMessage?.call(error) ?? apiFailureMessage(l, error),
            onRetry: () => ref.invalidate(provider),
            key: const Key('attendance-code-error'),
          ),
          data: (state) {
            final remaining = state.remainingAt(clock.now());
            final title = organizer
                ? l.attendanceCodeTitle
                : l.attendanceParticipantCodeTitle;
            final valid = remaining > Duration.zero;
            return ConfirmationSurface(
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                Text(
                  organizer
                      ? l.attendanceCodeHint
                      : l.attendanceParticipantCodeHint,
                ),
                if (valid) ...[
                  ConfirmationQrSurface(
                    key: const Key('attendance-code'),
                    value: state.code.code,
                    label: title,
                  ),
                  ConfirmationTimeNotice(
                    key: const Key('attendance-code-expires'),
                    message: l.attendanceCodeExpires(remaining.inSeconds),
                  ),
                  OutlinedButton.icon(
                    key: const Key('attendance-code-copy'),
                    onPressed: () => _copy(context, state.code.code),
                    icon: const Icon(Icons.copy),
                    label: Text(l.attendanceCodeCopy),
                  ),
                ] else
                  InlineNotice(
                    message: l.attendanceCodeExpired,
                    tone: NoticeTone.warning,
                  ),
                TextButton.icon(
                  key: const Key('attendance-code-refresh'),
                  onPressed: () => ref.invalidate(provider),
                  icon: const Icon(Icons.refresh),
                  label: Text(l.attendanceCodeRefresh),
                ),
              ],
            );
          },
        );
  }

  Future<void> _copy(BuildContext context, String code) async {
    try {
      await copyConfirmationCode(code);
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(context.l10n.errorUnexpected)));
      }
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.attendanceCodeCopied)));
  }
}

/// The state of the attendance window in the city of the event.
class _WindowNotice extends StatelessWidget {
  const _WindowNotice({
    required this.phase,
    required this.window,
    required this.cityTime,
  });

  final AttendancePhase phase;
  final AttendanceWindow window;
  final String Function(DateTime instant) cityTime;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final text = switch (phase) {
      AttendancePhase.before => l.attendanceWindowBefore(
        cityTime(window.opensAt),
      ),
      AttendancePhase.open => l.attendanceWindowOpen(cityTime(window.closesAt)),
      AttendancePhase.after => l.attendanceWindowAfter,
    };
    return InlineNotice(
      key: Key('attendance-window-${phase.name}'),
      message: text,
      leadingIcon: Icons.schedule,
      tone: phase == AttendancePhase.open
          ? NoticeTone.information
          : NoticeTone.warning,
    );
  }
}

/// One mark of the organiser's list.
class _MarkTile extends StatelessWidget {
  const _MarkTile({
    required this.item,
    required this.cityTime,
    required this.busy,
    required this.onRemove,
  });

  final AttendanceItemOutput item;
  final String Function(DateTime instant) cityTime;
  final bool busy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final removed = item.removedAt != null;
    return Card(
      margin: const EdgeInsets.only(top: CampusSpace.xs),
      child: ListTile(
        key: Key('attendance-item-${item.id}'),
        title: Text(item.participantName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.xs,
          children: [
            Text(
              [
                attendanceMethodName(l, item.method),
                cityTime(item.markedAt),
                if (!item.registered) l.attendanceNoLongerRegistered,
              ].join(' · '),
            ),
            StatusLabel(
              data: StatusViewData(
                label: removed ? l.attendanceRemoved : l.attendancePresent,
                tone: removed ? NoticeTone.information : NoticeTone.success,
              ),
            ),
          ],
        ),
        trailing: removed
            ? null
            : IconButton(
                key: Key('attendance-remove-${item.id}'),
                tooltip: l.attendanceRemove,
                onPressed: busy ? null : onRemove,
                icon: const Icon(Icons.person_remove_outlined),
              ),
      ),
    );
  }
}

class _FailureView extends StatelessWidget {
  const _FailureView({required this.message, required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return InlineNotice(
      message: message,
      tone: NoticeTone.error,
      action: TextButton(onPressed: onRetry, child: Text(l.errorRetry)),
    );
  }
}
