import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../listings/application/listings.dart';
import '../../listings/application/meeting.dart';
import '../../listings/domain/loan.dart';
import '../../profile/application/my_profile.dart'
    show citiesProvider, myProfileProvider;
import '../application/confirmation_code.dart';
import '../domain/qr_availability.dart';
import 'confirmation_code_field.dart';
import 'confirmation_privacy.dart';
import 'confirmation_surface.dart';
import 'qr_camera.dart';
import 'qr_scanner_screen.dart';

String confirmationCodePath(
  String listingId,
  String interactionId, {
  required bool presenting,
  QrAction action = QrAction.completion,
}) {
  final step = switch (action) {
    QrAction.completion => 'meeting',
    QrAction.loanHandover => 'handover',
    QrAction.loanReturn => 'return',
  };
  final mode = presenting ? 'show' : 'enter';
  return '/listings/$listingId/interactions/$interactionId/code/$step/$mode';
}

class ConfirmationCodeScreen extends ConsumerStatefulWidget {
  const ConfirmationCodeScreen({required this.flow, super.key});

  final CodeFlow flow;

  @override
  ConsumerState<ConfirmationCodeScreen> createState() =>
      _ConfirmationCodeScreenState();
}

class _ConfirmationCodeScreenState extends ConsumerState<ConfirmationCodeScreen>
    with WidgetsBindingObserver {
  final _input = PrivateCodeController();
  final _focus = FocusNode();
  Timer? _countdown;
  Timer? _poll;
  int _displayedSeconds = 0;
  bool _started = false;
  bool _refreshing = true;

  CodeFlow get _flow => widget.flow;
  (String, String) get _ids => (_flow.listingId, _flow.interactionId);
  ConfirmationCodeFlow get _session =>
      ref.read(confirmationCodeProvider(_flow).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _input.text = _session.pendingCode ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_reload(blocking: true));
    });
    if (_flow.presenting) {
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
        final seconds = _secondsLeft(_session.remaining);
        if (seconds != _displayedSeconds) setState(() {});
      });
      _poll = Timer.periodic(const Duration(seconds: 5), (_) {
        if (ModalRoute.isCurrentOf(context) == true &&
            _session.issued != null &&
            _session.remaining > Duration.zero) {
          unawaited(_reload());
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdown?.cancel();
    _poll?.cancel();
    _focus.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.isCurrentOf(context) == true) {
      unawaited(_reload(blocking: true));
    }
  }

  Future<void> _reload({bool blocking = false}) async {
    final interaction = meetingInteractionProvider(_ids);
    final listing = listingProvider(_flow.listingId);
    if (blocking) setState(() => _refreshing = true);
    if (!ref.read(interaction).isLoading) ref.invalidate(interaction);
    final listingState = ref.read(listing);
    if (!listingState.isLoading && (blocking || listingState.hasError)) {
      ref.invalidate(listing);
    }
    try {
      await Future.wait([
        ref.read(interaction.future),
        ref.read(listing.future),
      ]);
    } on Object {
      // The provider states carry the failure.
    }
    if (blocking && mounted) setState(() => _refreshing = false);
  }

  Future<void> _confirm() async {
    if (_input.text.length != 6) return;
    _focus.unfocus();
    await _session.confirm(_input.text);
    if (!mounted) return;
    final error = ref.read(confirmationCodeProvider(_flow)).error;
    if (codeProblem(error) == ProblemCode.confirmationCodeInvalid) {
      _input.selection = TextSelection.collapsed(offset: _input.text.length);
      _focus.requestFocus();
    }
  }

  void _issueInitial(ConfirmationCodeFlow session, AsyncValue<void> operation) {
    if (_started || ModalRoute.isCurrentOf(context) != true) return;
    _started = true;
    if (session.hasIssued || operation.isLoading || operation.hasError) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        unawaited(session.issue());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final interaction = ref.watch(meetingInteractionProvider(_ids));
    final listing = ref.watch(listingProvider(_flow.listingId));
    final operation = ref.watch(confirmationCodeProvider(_flow));
    final session = _session;
    final item = interaction.value;
    final value = listing.value;
    final title = _flow.presenting
        ? l.confirmationCodeShow
        : l.confirmationCodeEnter;
    final children = <Widget>[];
    final footer = <Widget>[];
    final result = session.result;
    final loadError = interaction.error ?? listing.error;
    final acknowledged =
        result != null && (result.completed || result.stage == loanIssuedStage);
    final retryableLoadError =
        loadError != null &&
        switch (ApiFailure.from(loadError)) {
          NetworkFailure() => true,
          ProblemFailure(:final status) => status >= 500,
          _ => false,
        };

    if ((_refreshing && _flow.presenting) ||
        (loadError == null && (item == null || value == null))) {
      children.add(const Center(child: CircularProgressIndicator()));
    } else if (loadError != null && !(acknowledged && retryableLoadError)) {
      children.add(
        InlineNotice(
          tone: NoticeTone.error,
          message: loadError is MeetingUnavailable
              ? l.qrScannerNotParticipant
              : codeFailureMessage(l, loadError),
        ),
      );
      footer.add(
        FilledButton(
          onPressed: () => unawaited(_reload(blocking: true)),
          child: Text(l.errorRetry),
        ),
      );
    } else {
      if (value != null) {
        children.add(
          MeetingConfirmationContext(
            listing: value,
            item: item,
            action: _flow.action,
            viewerId: ref.watch(myProfileProvider).value?.id,
          ),
        );
      }
      final authoritative = loadError == null && !interaction.isLoading
          ? item
          : null;
      final status = authoritative?.status ?? result?.status ?? item?.status;
      final stage = authoritative != null
          ? authoritative.stage
          : result?.stage ?? item?.stage;
      if (status == InteractionStatus.completed ||
          (_flow.action == QrAction.loanHandover && stage == loanIssuedStage)) {
        final completedAt = item?.completedAt ?? result?.completedAt;
        final due = item?.returnDueAt ?? result?.returnDueAt;
        final time = value == null
            ? null
            : completedAt != null
            ? l.qrCompletedAt(_cityTime(l, value, completedAt))
            : due != null
            ? l.loanReturnDue(_cityTime(l, value, due))
            : null;
        children.add(
          InlineNotice(
            tone: NoticeTone.success,
            message: [
              if (status == InteractionStatus.completed &&
                  authoritative != null &&
                  !completedWithQr(authoritative))
                l.qrScannerAlreadyCompleted
              else if (status == InteractionStatus.completed &&
                  _flow.action != QrAction.completion)
                l.loanQrReturnDone
              else if (status == InteractionStatus.completed)
                l.qrScannerSuccess
              else
                l.loanQrHandoverDone,
              ?time,
            ].join('\n'),
          ),
        );
        footer.add(
          FilledButton(onPressed: () => context.pop(), child: Text(l.qrDone)),
        );
      } else if (item != null &&
          value != null &&
          qrInteractionState(value.kind, item, action: _flow.action) ==
              QrInteractionState.available) {
        if (_flow.presenting) {
          _issueInitial(session, operation);
          _present(l, value, session, operation, children, footer);
        } else {
          _enter(l, session, operation, children, footer);
        }
      } else {
        children.add(
          InlineNotice(
            message: status == InteractionStatus.accepted
                ? l.qrScannerStageUnavailable
                : l.qrScannerNotAccepted,
          ),
        );
      }
    }
    return ConfirmationFlowScaffold(
      title: title,
      footer: footer,
      children: children,
    );
  }

  void _present(
    AppLocalizations l,
    ListingOutput listing,
    ConfirmationCodeFlow session,
    AsyncValue<void> operation,
    List<Widget> children,
    List<Widget> footer,
  ) {
    final issued = session.issued;
    final seconds = _displayedSeconds = _secondsLeft(session.remaining);
    if (operation.isLoading || (!session.hasIssued && !operation.hasError)) {
      children.add(const Center(child: CircularProgressIndicator()));
      return;
    }
    if (operation.error case final error?) {
      children.add(_errorNotice(l, error));
    } else if (issued != null && seconds > 0) {
      children.addAll([
        ConfirmationSurface(
          children: [
            Text(l.confirmationCodeShowHint, textAlign: TextAlign.center),
            ConfirmationCodeDigits(
              digits: issued.code,
              label: l.confirmationCodeField,
            ),
            TextButton.icon(
              onPressed: () async {
                try {
                  await copyConfirmationCode(issued.code);
                } on Object {
                  return;
                }
                if (!mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(l.attendanceCodeCopied)),
                );
              },
              icon: const Icon(Icons.copy),
              label: Text(l.attendanceCodeCopy),
            ),
          ],
        ),
        ConfirmationTimeNotice(
          message: l.confirmationCodeCountdown(
            '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}',
          ),
        ),
        Text(l.qrPresenterValidUntil(_cityTime(l, listing, issued.expiresAt))),
      ]);
      return;
    } else {
      children.add(
        InlineNotice(
          tone: NoticeTone.warning,
          message: l.confirmationCodeEnded,
        ),
      );
    }
    if (codeProblem(operation.error) !=
        ProblemCode.confirmationCodeAttemptsExceeded) {
      footer.add(
        FilledButton(
          key: const Key('confirmation-code-issue'),
          onPressed: () => unawaited(session.issue()),
          child: Text(
            operation.hasError ? l.errorRetry : l.confirmationCodeRenew,
          ),
        ),
      );
    }
  }

  int _secondsLeft(Duration remaining) =>
      remaining.isNegative ? 0 : (remaining.inMilliseconds / 1000).ceil();

  void _enter(
    AppLocalizations l,
    ConfirmationCodeFlow session,
    AsyncValue<void> operation,
    List<Widget> children,
    List<Widget> footer,
  ) {
    final problem = codeProblem(operation.error);
    final exhausted = problem == ProblemCode.confirmationCodeAttemptsExceeded;
    final expired = problem == ProblemCode.confirmationCodeExpired;
    final busy = operation.isLoading || _refreshing;
    final retry = session.hasUnresolvedEntry && !busy;
    final canConfirm = !busy && !exhausted && _input.text.length == 6;
    if (!exhausted && !expired) {
      children.add(
        ConfirmationSurface(
          children: [
            Semantics(
              header: true,
              child: Text(
                l.confirmationCodePrompt,
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
            ),
            Text(l.confirmationCodeEnterHint, textAlign: TextAlign.center),
            ConfirmationCodeField(
              controller: _input,
              focusNode: _focus,
              readOnly: busy || retry,
              available: !_refreshing,
              label: l.confirmationCodeField,
              onChanged: (_) {
                session.edit();
                setState(() {});
              },
              onSubmitted: (_) {
                if (canConfirm) unawaited(_confirm());
              },
            ),
          ],
        ),
      );
    }
    if (operation.error case final error?) children.add(_errorNotice(l, error));
    if (busy) children.add(const Center(child: CircularProgressIndicator()));
    if (expired) {
      footer.add(
        FilledButton(
          onPressed: busy
              ? null
              : () {
                  _input.clear();
                  session.edit();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _focus.requestFocus();
                  });
                },
          child: Text(l.confirmationCodeEnterNew),
        ),
      );
    } else if (!exhausted) {
      footer.add(
        FilledButton(
          key: const Key('confirmation-code-confirm'),
          onPressed: canConfirm ? () => unawaited(_confirm()) : null,
          child: Text(retry ? l.errorRetry : l.confirmationCodeCheck),
        ),
      );
    }
    if (!busy && !retry && ref.watch(meetingQrScannerProvider)) {
      footer.add(
        OutlinedButton.icon(
          onPressed: () => context.pushReplacement(
            qrScanPath(
              _flow.listingId,
              _flow.interactionId,
              action: _flow.action,
            ),
          ),
          icon: const Icon(Icons.camera_alt_outlined, size: CampusSpace.lg),
          label: Text(l.confirmationCodeScan),
        ),
      );
    }
  }

  Widget _errorNotice(AppLocalizations l, Object error) => InlineNotice(
    tone: codeProblem(error) == ProblemCode.confirmationCodeExpired
        ? NoticeTone.warning
        : NoticeTone.error,
    message: codeFailureMessage(l, error),
  );

  String _cityTime(
    AppLocalizations l,
    ListingOutput listing,
    DateTime instant,
  ) {
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((city) => city.id == listing.cityId)
        .firstOrNull
        ?.name;
    return formatCityTime(
      instant,
      timezone: listing.cityTimezone,
      city: city ?? listing.cityTimezone,
      l10n: l,
      alwaysShowZone: true,
    );
  }
}
