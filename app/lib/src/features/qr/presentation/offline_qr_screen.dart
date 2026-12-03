import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/database/app_database.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/flow_scaffold.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../listings/application/meeting.dart';
import '../../listings/presentation/interaction_timeline_screen.dart';
import '../../profile/application/my_profile.dart';
import '../application/offline_qr_meeting.dart';
import '../application/offline_qr_queue.dart';
import '../application/qr_messages.dart';
import '../data/offline_qr_store.dart';
import '../domain/qr_availability.dart';
import '../domain/qr_document.dart';
import 'meeting_qr_code.dart';
import 'qr_camera.dart';

Future<void> openOfflineQr(
  BuildContext context,
  String listingId,
  String interactionId, {
  QrScanDocument? initialScan,
  QrAction? preferredAction,
  bool closeSheet = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (closeSheet) Navigator.of(context).pop();
  return navigator.push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: 'offline-qr'),
      builder: (context) => OfflineQrScreen(
        listingId: listingId,
        interactionId: interactionId,
        initialScan: initialScan,
        preferredAction: preferredAction,
      ),
    ),
  );
}

class OfflineQrScreen extends ConsumerStatefulWidget {
  const OfflineQrScreen({
    required this.listingId,
    required this.interactionId,
    this.initialScan,
    this.preferredAction,
    super.key,
  });

  final String listingId;
  final String interactionId;
  final QrScanDocument? initialScan;
  final QrAction? preferredAction;

  @override
  ConsumerState<OfflineQrScreen> createState() => _OfflineQrScreenState();
}

class _OfflineQrScreenState extends ConsumerState<OfflineQrScreen> {
  (String, String) get _ids =>
      (widget.listingId.toLowerCase(), widget.interactionId.toLowerCase());

  bool _busy = false;
  bool _needsPreparation = false;
  bool _cameraOpen = false;
  bool _anotherCode = false;
  QrAction? _chosenAction;
  (QrScanDocument, OfflineQrPayload)? _candidate;
  (QrScanDocument, DateTime, DateTime)? _shown;
  Timer? _expiry;
  AppLifecycleListener? _lifecycle;
  String? _error;

  @override
  void initState() {
    super.initState();
    _chosenAction = widget.preferredAction;
    _lifecycle = AppLifecycleListener(onResume: _checkExpiry);
    if (widget.initialScan case final document?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _readScan(document, ref.read(offlineQrMeetingProvider(_ids)).value);
        }
      });
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _expiry?.cancel();
    super.dispose();
  }

  void _checkExpiry() {
    final shown = _shown;
    if (shown == null) return;
    final remaining = shown.$2.difference(clock.now());
    _expiry?.cancel();
    if (remaining <= Duration.zero) {
      setState(() {
        _shown = null;
        _error = context.l10n.qrScannerExpired;
      });
    } else {
      _expiry = Timer(remaining, _checkExpiry);
    }
  }

  Future<void> _operate(Future<void> Function() operation) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error) {
          OfflineQrAccessDenied() => context.l10n.qrScannerNotParticipant,
          OfflineQrConfirmationConflict() => context.l10n.offlineQrConflict,
          OfflineQrPreparationRequired() => context.l10n.offlineQrPrepareHint,
          _ => qrPresenterFailureMessage(context.l10n, error),
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _show(OfflineQrMeeting meeting, QrAction action) async {
    final owner = ref.read(offlineQrOwnerProvider).asData?.value;
    final shown = await createOfflineQr(ref, _ids, meeting, action);
    if (!mounted || owner != ref.read(offlineQrOwnerProvider).asData?.value) {
      return;
    }
    setState(() => _shown = shown);
    _checkExpiry();
  }

  void _readScan(QrScanDocument? document, OfflineQrMeeting? meeting) {
    final l = context.l10n;
    final payload = document?.offlinePayload;
    final error = payload != null
        ? _scanProblem(payload, meeting)
        : document?.decodedPayload != null
        ? ref.read(networkStatusProvider)
              ? l.offlineQrOnlineCode
              : l.offlineQrSwapRoles
        : l.qrScannerMalformed;
    setState(() {
      _cameraOpen = false;
      _candidate = error == null && document != null && payload != null
          ? (document, payload)
          : null;
      _error = error;
    });
  }

  String? _scanProblem(OfflineQrPayload payload, OfflineQrMeeting? meeting) {
    final l = context.l10n;
    final me = meeting?.viewerId ?? ref.read(myProfileProvider).value?.id;
    final presenter = payload.meeting.presenterId.toLowerCase();
    if (payload.meeting.listingId.toLowerCase() != _ids.$1 ||
        payload.meeting.interactionId.toLowerCase() != _ids.$2) {
      return l.qrScannerWrongInteraction;
    }
    if (presenter == me?.toLowerCase()) return l.qrScannerOwnCode;
    if (meeting != null && presenter != meeting.otherId.toLowerCase()) {
      return l.qrScannerNotParticipant;
    }
    return null;
  }

  Future<void> _prepare(OfflineQrMeeting meeting) async {
    await prepareOfflineQr(ref, _ids, meeting);
    if (mounted) setState(() => _needsPreparation = false);
  }

  Future<void> _save(OfflineQrMeeting? meeting) async {
    final candidate = _candidate;
    if (candidate == null) return;
    final error = _scanProblem(candidate.$2, meeting);
    if (error != null) {
      setState(() {
        _candidate = null;
        _error = error;
      });
      return;
    }
    await ref.read(offlineQrQueueProvider).enqueue(candidate.$1, candidate.$2);
    if (mounted) {
      setState(() {
        _candidate = null;
        _anotherCode = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (!supportsOfflineQr) {
      return FlowScaffold(
        title: l.offlineQrTitle,
        children: [InlineNotice(message: l.offlineQrAndroidOnly)],
      );
    }
    final owner = ref.watch(offlineQrOwnerProvider).asData?.value;
    final state = ref.watch(offlineQrMeetingProvider(_ids));
    final meeting = state.value;
    final online = ref.watch(networkStatusProvider);
    final scans = ref.watch(offlineQrScansProvider(_ids));
    final candidate = _candidate;
    final shown = _shown;
    final actions = meeting?.actions ?? const [];
    final needsPreparation = _needsPreparation || meeting?.preparation == null;
    final action = actions.length == 1 ? actions.single : _chosenAction;
    final accessDenied =
        state.error is OfflineQrAccessDenied ||
        state.error is MeetingUnavailable ||
        switch (state.error) {
          final Object error => switch (ApiFailure.from(error)) {
            ProblemFailure(status: 401 || 403 || 404) => true,
            _ => false,
          },
          _ => false,
        };
    ref.listen(offlineQrOwnerProvider, (previous, next) {
      final lastOwner = previous?.asData?.value;
      if (lastOwner == null || lastOwner == next.asData?.value) return;
      _expiry?.cancel();
      setState(() {
        _shown = null;
        _candidate = null;
        _cameraOpen = false;
        _chosenAction = null;
        _needsPreparation = false;
        _anotherCode = false;
        _error = null;
      });
    });
    final busy = _busy || owner == null;
    final canScan = !busy && !accessDenied && (!online || meeting != null);
    final rows =
        scans.value?.where((row) => row.owner == owner).toList() ?? const [];
    final showResults = candidate == null && !_cameraOpen && shown == null;
    final offerCodes = _anotherCode || rows.isEmpty;
    return FlowScaffold(
      title: l.offlineQrTitle,
      titleStyle: Theme.of(context).textTheme.headlineSmall
          ?.copyWith(fontWeight: FontWeight.w700),
      pinFooter: true,
      footer: [
        if (candidate != null) ...[
          FilledButton(
            onPressed: !canScan ? null : () => _operate(() => _save(meeting)),
            child: Text(l.offlineQrSave),
          ),
          TextButton(
            onPressed: busy ? null : () => setState(() => _candidate = null),
            child: Text(l.offlineQrDiscard),
          ),
        ] else if (_cameraOpen)
          OutlinedButton(
            onPressed: () => setState(() => _cameraOpen = false),
            child: Text(l.offlineQrDiscard),
          )
        else ...[
          if (shown != null)
            TextButton(
              onPressed: () => setState(() {
                _expiry?.cancel();
                _shown = null;
              }),
              child: Text(l.qrDone),
            ),
          if (rows.isNotEmpty && !_anotherCode && shown == null)
            FilledButton(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.pop(context);
                router.go(interactionTimelinePath(_ids.$1, _ids.$2));
              },
              child: Text(l.offlineQrOpenTask),
            ),
          if (offerCodes &&
              !accessDenied &&
              actions.isNotEmpty &&
              shown == null &&
              meeting != null)
            if (needsPreparation)
              FilledButton(
                onPressed: busy || !online
                    ? null
                    : () => _operate(() => _prepare(meeting)),
                child: Text(l.offlineQrPrepare),
              )
            else
              FilledButton(
                onPressed: busy || action == null || !actions.contains(action)
                    ? null
                    : () => _operate(() => _show(meeting, action)),
                child: Text(l.offlineQrShow),
              ),
          if (offerCodes && canScan && shown == null)
            OutlinedButton.icon(
              onPressed: () => setState(() {
                _error = null;
                _cameraOpen = true;
              }),
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(l.offlineQrScan),
            ),
          if (!offerCodes && rows.any((scan) => scan.outcome == null))
            TextButton(
              onPressed: busy
                  ? null
                  : ref.read(offlineQrQueueProvider).checkConnection,
              child: Text(l.offlineQrRetryConnection),
            ),
          if (!offerCodes && canScan && shown == null)
            TextButton(
              onPressed: () => setState(() => _anotherCode = true),
              child: Text(l.offlineQrAnotherCode),
            ),
        ],
      ],
      children: [
        if (_error case final error?)
          InlineNotice(message: error, tone: NoticeTone.error),
        if (state.error case final error?)
          InlineNotice(
            message: accessDenied
                ? l.qrScannerNotParticipant
                : qrPresenterFailureMessage(l, error),
            tone: NoticeTone.error,
          ),
        if (scans.hasError)
          InlineNotice(message: l.errorUnexpected, tone: NoticeTone.error),
        if (actions.isEmpty &&
            meeting != null &&
            rows.isEmpty &&
            candidate == null &&
            !_cameraOpen)
          InlineNotice(message: l.qrScannerNotAccepted),
        if (showResults && !offerCodes)
          for (final scan in rows)
            _OfflineQrResult(scan: scan, meeting: meeting),
        if (meeting != null && offerCodes)
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(title: Text(meeting.title)),
          ),
        if (candidate != null) ...[
          InlineNotice(
            title: _actionLabel(l, candidate.$2.action),
            message: l.offlineQrConfirmHint,
          ),
          if (meeting != null)
            Text(_localTime(context, candidate.$2.meeting.issuedAt, meeting)),
        ] else if (_cameraOpen)
          Column(
            children: [
              Text(l.offlineQrScanHint),
              const SizedBox(height: CampusSpace.md),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      CampusGeometry.cardRadius,
                    ),
                    child: ref.watch(qrCameraBuilderProvider)(context, (raw) {
                      if (_cameraOpen) {
                        _readScan(QrScanDocument.fromEncoded(raw), meeting);
                      }
                    }),
                  ),
                ),
              ),
            ],
          )
        else if (shown != null &&
            !accessDenied &&
            actions.contains(action)) ...[
          InlineNotice(
            title: _actionLabel(l, action!),
            message: l.offlineQrShowHint,
          ),
          LayoutBuilder(
            builder: (context, constraints) => MeetingQrCode(
              document: shown.$1,
              size: math.min(300, constraints.maxWidth - CampusSpace.md * 2),
              semanticsLabel: l.offlineQrTitle,
            ),
          ),
          if (meeting != null)
            Text(l.offlineQrExpires(_localTime(context, shown.$3, meeting))),
        ] else if (offerCodes && actions.isNotEmpty && needsPreparation)
          InlineNotice(
            title: l.offlineQrPrepareTitle,
            message: l.offlineQrPrepareHint,
          ),
        if (offerCodes && showResults && actions.length > 1)
          Wrap(
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.sm,
            children: [
              for (final option in actions)
                ChoiceChip(
                  label: Text(_actionLabel(l, option)),
                  selected: action == option,
                  onSelected: (selected) =>
                      setState(() => _chosenAction = selected ? option : null),
                ),
            ],
          ),
        if (_busy || (rows.isEmpty && online && state.isLoading))
          const LinearProgressIndicator(),
      ],
    );
  }
}

class _OfflineQrResult extends StatelessWidget {
  const _OfflineQrResult({required this.scan, required this.meeting});

  final OfflineQrScanRow scan;
  final OfflineQrMeeting? meeting;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final outcome = scan.outcome;
    final (title, description, tone, icon) = switch (outcome) {
      'confirmed' => (
        l.offlineQrConfirmed,
        l.offlineQrConfirmedHint,
        NoticeTone.success,
        null,
      ),
      'alreadyConfirmed' => (
        l.offlineQrAlreadyConfirmed,
        l.offlineQrConfirmedHint,
        NoticeTone.success,
        null,
      ),
      'rejected' => (
        l.offlineQrRejected,
        _rejection(l, scan.problemCode),
        NoticeTone.error,
        null,
      ),
      _ => (
        l.offlineQrPending,
        l.offlineQrPendingHint,
        NoticeTone.warning,
        Icons.schedule,
      ),
    };
    final action = _actionLabel(l, QrAction.values.byName(scan.action));
    final target = meeting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InlineNotice(
          key: ValueKey('offline-qr-${outcome ?? 'pending'}'),
          title: title,
          message: description,
          tone: tone,
          leadingIcon: icon,
          titleWeight: FontWeight.w700,
        ),
        const SizedBox(height: CampusSpace.sm),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const ExcludeSemantics(child: Icon(Icons.layers_outlined)),
            title: Text(target?.title ?? action),
            subtitle: Text(
              [
                if (target != null) action,
                if (target != null) _localTime(context, scan.issuedAt, target),
              ].join('\n'),
            ),
          ),
        ),
      ],
    );
  }

  String _rejection(AppLocalizations l, String? raw) {
    final code = raw == null ? null : ProblemCode.fromJson(raw);
    return switch (code) {
      ProblemCode.qrKeyInvalid => l.offlineQrKeyInvalid,
      ProblemCode.qrConfirmationConflict => l.offlineQrConflict,
      ProblemCode.qrAcceptanceUnknown => l.offlineQrAcceptanceUnknown,
      null => l.errorUnexpected,
      _ => qrScanFailureMessage(
        l,
        ProblemFailure(
          Problem(type: 'about:blank', title: '', status: 409, code: code),
        ),
      ),
    };
  }
}

String _actionLabel(AppLocalizations l, QrAction action) => switch (action) {
  QrAction.completion => l.offlineQrCompleteAction,
  QrAction.loanHandover => l.offlineQrHandoverAction,
  QrAction.loanReturn => l.offlineQrReturnAction,
};

String _localTime(
  BuildContext context,
  DateTime at,
  OfflineQrMeeting meeting,
) => formatCityTime(
  at,
  timezone: meeting.timezone,
  city: meeting.timezone,
  l10n: context.l10n,
  includeDate: true,
);
