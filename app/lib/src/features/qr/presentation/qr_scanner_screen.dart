import 'dart:async';

import 'package:campus/src/features/qr/presentation/offline_qr_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/telegram/telegram_mini_app.dart';
import '../../../core/time/city_time.dart';
import '../../listings/application/listings.dart';
import '../../listings/application/meeting.dart';
import '../../profile/application/my_profile.dart';
import '../application/offline_qr_queue.dart';
import '../application/qr_messages.dart';
import '../domain/qr_availability.dart';
import '../domain/qr_document.dart';
import 'confirmation_code_screen.dart';
import 'confirmation_surface.dart';
import 'qr_camera.dart';
import 'qr_presenter_screen.dart' show qrShowPath;
import 'telegram_qr_capture.dart';

/// Route of the scanning side of the online QR confirmation of [action] for
/// [interactionId] of [listingId].
String qrScanPath(
  String listingId,
  String interactionId, {
  QrAction action = QrAction.completion,
}) => '${qrShowPath(listingId, interactionId, action: action)}/scan';

/// The steps of one scan.
enum _ScanPhase { loading, scanning, sending, success, failure }

/// The scanning side of the online QR confirmation.
///
/// A scanned code is sent to the server with an `Idempotency-Key` that is
/// kept while the same code is retried, so a lost response is confirmed once,
/// never twice. The result is always the server answer; a network failure
/// shows an error and retries the same request (ТЗ п. 5.1.1, модуль 5,
/// пункт 1).
class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({
    required this.listingId,
    required this.interactionId,
    this.action = QrAction.completion,
    super.key,
  });

  final String listingId;
  final String interactionId;

  /// The step the scanned code confirms; a loan has two of them.
  final QrAction action;

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen>
    with WidgetsBindingObserver {
  _ScanPhase _phase = _ScanPhase.loading;
  QrScanDocument? _document;
  String? _idempotencyKey;
  QrScanOutput? _result;
  QrScanProblem? _problem;
  String? _error;
  bool _retryable = false;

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
    // The other participant may have scanned while this screen was in the
    // background; on return the authoritative interaction state is read.
    if (state == AppLifecycleState.resumed &&
        (_phase == _ScanPhase.scanning || _phase == _ScanPhase.loading)) {
      ref.invalidate(meetingInteractionProvider(_ids));
      ref.invalidate(listingProvider(widget.listingId));
    }
  }

  Future<void> _reload() async {
    final interaction = meetingInteractionProvider(_ids);
    final listing = listingProvider(widget.listingId);
    ref
      ..invalidate(interaction)
      ..invalidate(listing);
    try {
      await Future.wait([
        ref.read(interaction.future),
        ref.read(listing.future),
      ]);
    } on Object {
      // The provider states carry the failure; the screen shows it.
    }
  }

  void _onScanned(String raw) {
    if (_phase != _ScanPhase.scanning) return;
    if (QrScanDocument.fromEncoded(raw) case final document?
        when supportsOfflineQr && document.offlinePayload != null) {
      unawaited(_openOfflineScan(document));
      return;
    }
    final me = ref.read(myProfileProvider).value?.id;
    final scanned = readScannedQr(
      raw,
      listingId: widget.listingId,
      interactionId: widget.interactionId,
      viewerId: me,
    );
    switch (scanned) {
      case RejectedQr(:final problem):
        setState(() {
          _phase = _ScanPhase.failure;
          _problem = problem;
          _retryable = false;
          _error = qrScanProblemMessage(context.l10n, problem);
        });
      case UsableQr()
          when supportsOfflineQr && !ref.read(networkStatusProvider):
        setState(() {
          _phase = _ScanPhase.failure;
          _error = context.l10n.offlineQrSwapRoles;
        });
      case UsableQr(:final document):
        setState(() {
          _phase = _ScanPhase.sending;
          _document = document;
          _idempotencyKey = const Uuid().v7();
          _problem = null;
          _error = null;
          _retryable = false;
        });
        unawaited(_send());
    }
  }

  Future<void> _openOfflineScan([QrScanDocument? document]) async {
    final previous = _phase;
    setState(() => _phase = _ScanPhase.sending);
    await openOfflineQr(
      context,
      _ids.$1,
      _ids.$2,
      initialScan: document,
      preferredAction: widget.action,
    );
    if (mounted) setState(() => _phase = previous);
  }

  Future<void> _send() async {
    final document = _document;
    final idempotencyKey = _idempotencyKey;
    if (document == null || idempotencyKey == null) return;
    try {
      final api = ref.read(campusApiProvider).qr;
      final body = QrScanInput(
        payload: document.payload,
        signature: document.signature,
      );
      final options = Options(headers: {idempotencyKeyHeader: idempotencyKey});
      final result = switch (widget.action) {
        QrAction.completion => await api.scanQr(
          listingId: widget.listingId,
          interactionId: widget.interactionId,
          body: body,
          options: options,
        ),
        QrAction.loanHandover => await api.handOverLoan(
          listingId: widget.listingId,
          interactionId: widget.interactionId,
          body: body,
          options: options,
        ),
        QrAction.loanReturn => await api.returnLoan(
          listingId: widget.listingId,
          interactionId: widget.interactionId,
          body: body,
          options: options,
        ),
      };
      if (!mounted) return;
      setState(() {
        _phase = _ScanPhase.success;
        _result = result;
        _error = null;
      });
      refreshInteractionLists(ref);
      ref.invalidate(meetingInteractionProvider(_ids));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _ScanPhase.failure;
        _problem = null;
        _retryable = ApiFailure.from(error) is NetworkFailure;
        _error = qrScanFailureMessage(context.l10n, error);
      });
    }
  }

  void _retry() {
    setState(() {
      _phase = _ScanPhase.sending;
      _error = null;
    });
    unawaited(_send());
  }

  void _scanAgain() {
    setState(() {
      _phase = _ScanPhase.scanning;
      _document = null;
      _idempotencyKey = null;
      _result = null;
      _problem = null;
      _error = null;
      _retryable = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!meetingQrCameraSupported) {
      return ConfirmationCodeScreen(
        flow: (
          listingId: widget.listingId,
          interactionId: widget.interactionId,
          action: widget.action,
          presenting: false,
        ),
      );
    }
    final l = context.l10n;
    final interaction = ref.watch(meetingInteractionProvider(_ids));
    final listing = ref.watch(listingProvider(widget.listingId));
    final cities = ref.watch(citiesProvider).value;
    final offline = supportsOfflineQr && !ref.watch(networkStatusProvider);
    final Widget body;
    if (_phase == _ScanPhase.success && _result != null) {
      body = _success(l, _result!, listing.value, cities);
    } else if (_phase == _ScanPhase.failure) {
      body = _failure(l);
    } else {
      body = switch ((interaction, listing)) {
        (AsyncData(value: final item), AsyncData(value: final listing)) =>
          _content(l, item, listing, cities),
        (AsyncError(:final error), _) || (_, AsyncError(:final error)) =>
          _loadFailure(l, error, offline: offline),
        _ => const Center(child: CircularProgressIndicator()),
      };
    }
    final item = interaction.asData?.value;
    final target = listing.asData?.value;
    final viewerId = ref.watch(myProfileProvider).value?.id;
    final canEnterCode =
        item != null &&
        target != null &&
        qrInteractionState(target.kind, item, action: widget.action) ==
            QrInteractionState.available &&
        (_phase == _ScanPhase.scanning || _phase == _ScanPhase.failure);
    return ConfirmationFlowScaffold(
      title: _title(l),
      actions: [
        if (supportsOfflineQr)
          IconButton(
            tooltip: l.offlineQrEntry,
            icon: const Icon(Icons.wifi_off_outlined),
            onPressed: _phase == _ScanPhase.sending ? null : _openOfflineScan,
          ),
      ],
      footer: [
        if (canEnterCode)
          FilledButton.tonalIcon(
            onPressed: () => context.pushReplacement(
              confirmationCodePath(
                widget.listingId,
                widget.interactionId,
                presenting: false,
                action: widget.action,
              ),
            ),
            icon: const Icon(Icons.dialpad_outlined),
            label: Text(l.confirmationCodeEnter),
          ),
      ],
      children: [
        if (item != null && target != null)
          MeetingConfirmationContext(
            listing: target,
            item: item,
            action: widget.action,
            viewerId: viewerId,
          ),
        body,
      ],
    );
  }

  Widget _content(
    AppLocalizations l,
    InteractionOutput item,
    ListingOutput listing,
    List<CityOut>? cities,
  ) {
    switch (qrInteractionState(listing.kind, item, action: widget.action)) {
      case QrInteractionState.available:
        return _available(l);
      case QrInteractionState.completedWithQr:
        return _completed(l, item, listing, cities);
      case QrInteractionState.completedOtherwise:
        return _message(l.qrScannerAlreadyCompleted);
      case QrInteractionState.notAccepted:
        return _message(l.qrScannerNotAccepted);
      case QrInteractionState.unavailable:
        return _message(switch (widget.action) {
          QrAction.loanHandover => l.loanQrHandoverUnavailable,
          QrAction.loanReturn => l.loanQrReturnUnavailable,
          QrAction.completion => l.qrScannerUnavailable,
        });
    }
  }

  Widget _available(AppLocalizations l) {
    if (_phase == _ScanPhase.sending) {
      return InlineNotice(
        key: const Key('qr-scanner-sending'),
        message: l.qrScannerSending,
        leadingIcon: Icons.sync,
      );
    }
    if (_phase == _ScanPhase.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _phase == _ScanPhase.loading) {
          setState(() => _phase = _ScanPhase.scanning);
        }
      });
      return const Center(child: CircularProgressIndicator());
    }
    final telegram = ref.watch(telegramMiniAppProvider);
    if (telegram != null) {
      return telegram.canScanQr
          ? TelegramQrCapture(app: telegram, onScanned: _onScanned)
          : _message(l.qrScannerCameraUnsupported);
    }
    final camera = ref.watch(qrCameraBuilderProvider);
    return Column(
      spacing: CampusSpace.md,
      children: [
        ConfirmationCameraFrame(
          key: const Key('qr-scanner-camera'),
          child: camera(context, _onScanned),
        ),
        Text(_intro(l), textAlign: TextAlign.center),
      ],
    );
  }

  Widget _completed(
    AppLocalizations l,
    InteractionOutput item,
    ListingOutput listing,
    List<CityOut>? cities,
  ) {
    final completedAt = item.completedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        InlineNotice(
          key: const Key('qr-scanner-completed'),
          message: qrActionIsLoan(widget.action)
              ? l.loanQrAlreadyReturned
              : l.qrScannerAlreadyConfirmed,
          tone: NoticeTone.success,
        ),
        if (completedAt != null)
          Text(l.qrCompletedAt(_cityTime(l, completedAt, listing, cities))),
      ],
    );
  }

  Widget _success(
    AppLocalizations l,
    QrScanOutput result,
    ListingOutput? listing,
    List<CityOut>? cities,
  ) {
    final completedAt = result.completedAt;
    final returnDueAt = result.returnDueAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        InlineNotice(
          key: const Key('qr-scanner-success'),
          tone: NoticeTone.success,
          message: switch (widget.action) {
            QrAction.completion => l.qrScannerSuccess,
            QrAction.loanHandover => l.loanQrHandoverDone,
            QrAction.loanReturn => l.loanQrReturnDone,
          },
        ),
        if (returnDueAt != null && listing != null)
          Text(
            l.loanReturnDue(_cityTime(l, returnDueAt, listing, cities)),
            key: const Key('qr-scanner-return-due'),
          ),
        if (completedAt != null && listing != null)
          Text(l.qrCompletedAt(_cityTime(l, completedAt, listing, cities))),
        FilledButton(
          key: const Key('qr-scanner-done'),
          onPressed: () => context.pop(),
          child: Text(l.qrDone),
        ),
      ],
    );
  }

  String _title(AppLocalizations l) => switch (widget.action) {
    QrAction.completion => l.qrScannerTitle,
    QrAction.loanHandover => l.loanQrHandoverScanTitle,
    QrAction.loanReturn => l.loanQrReturnScanTitle,
  };

  String _intro(AppLocalizations l) => switch (widget.action) {
    QrAction.completion => l.qrScannerIntro,
    QrAction.loanHandover => l.loanQrHandoverScanIntro,
    QrAction.loanReturn => l.loanQrReturnScanIntro,
  };

  Widget _failure(AppLocalizations l) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: CampusSpace.sm,
    children: [
      InlineNotice(
        key: const Key('qr-scanner-error'),
        message: _error ?? l.errorUnexpected,
        tone: NoticeTone.error,
      ),
      if (_problem == null && _retryable)
        FilledButton(
          key: const Key('qr-scanner-retry'),
          onPressed: _retry,
          child: Text(l.errorRetry),
        ),
      OutlinedButton(
        key: const Key('qr-scanner-again'),
        onPressed: _scanAgain,
        child: Text(l.qrScannerScanAgain),
      ),
    ],
  );

  Widget _message(String message) =>
      InlineNotice(key: const Key('qr-scanner-state'), message: message);

  Widget _loadFailure(
    AppLocalizations l,
    Object error, {
    required bool offline,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: CampusSpace.sm,
    children: [
      InlineNotice(
        key: const Key('qr-scanner-load-error'),
        message: qrScanFailureMessage(l, error),
        tone: NoticeTone.error,
      ),
      FilledButton(
        onPressed: () => unawaited(_reload()),
        child: Text(l.errorRetry),
      ),
      if (offline)
        OutlinedButton(
          onPressed: _openOfflineScan,
          child: Text(l.offlineQrEntry),
        ),
    ],
  );

  String _cityTime(
    AppLocalizations l,
    DateTime instant,
    ListingOutput listing,
    List<CityOut>? cities,
  ) {
    final city =
        cities?.where((city) => city.id == listing.cityId).firstOrNull?.name ??
        listing.cityTimezone;
    return formatCityTime(
      instant,
      timezone: listing.cityTimezone,
      city: city,
      l10n: l,
      includeDate: true,
    );
  }
}
