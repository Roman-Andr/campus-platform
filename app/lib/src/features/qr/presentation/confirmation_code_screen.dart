import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/feedback_panel.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../listings/application/listings.dart';
import '../../listings/application/meeting.dart';
import '../../listings/domain/loan.dart';
import '../../listings/presentation/listing_photos.dart';
import '../../profile/application/my_profile.dart'
    show citiesProvider, myProfileProvider;
import '../application/confirmation_code.dart';
import '../domain/qr_availability.dart';
import 'confirmation_code_field.dart';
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
  final _input = TextEditingController();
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

    if (_refreshing || (loadError == null && (item == null || value == null))) {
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
      if (value != null) children.add(_summary(value, item, l));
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
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        centerTitle: true,
        backgroundColor: colors.surface,
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.surfaceContainer, colors.surface],
          ),
        ),
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                padding: CampusSpace.page,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final child in children) ...[
                      child,
                      const SizedBox(height: CampusSpace.md),
                    ],
                    for (final action in footer) ...[
                      action,
                      const SizedBox(height: CampusSpace.sm),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(
    ListingOutput listing,
    InteractionOutput? item,
    AppLocalizations l,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = CampusColors.of(context);
    final dark = colors.brightness == Brightness.dark;
    final me = ref.watch(myProfileProvider).value?.id;
    final other = me == null || item == null
        ? null
        : me == listing.authorId
        ? item.participantName
        : listing.authorName;
    final step = switch (_flow.action) {
      QrAction.completion
          when listing.kind == 'giveaway' || listing.kind == 'exchange' =>
        l.confirmationCodeHandover,
      QrAction.completion => l.meetingTitle,
      QrAction.loanHandover => l.confirmationCodeHandover,
      QrAction.loanReturn => l.confirmationCodeReturn,
    };
    return Card(
      margin: EdgeInsets.zero,
      color: _cardColor(colors),
      child: Padding(
        padding: const EdgeInsets.all(CampusSpace.sm + CampusSpace.xs),
        child: Row(
          children: [
            if (listing.previewUrl case final url? when url.isNotEmpty) ...[
              SizedBox.square(
                dimension: CampusGeometry.target * 2,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                  child: ListingPreview(listing: listing),
                ),
              ),
              const SizedBox(width: CampusSpace.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: dark
                          ? Color.lerp(
                              status.highlightSurface,
                              status.onWarning,
                              .85,
                            )
                          : status.highlightSurface,
                      shape: const StadiumBorder(),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CampusSpace.sm,
                        vertical: CampusSpace.xs,
                      ),
                      child: Text(
                        step,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: dark ? colors.surface : colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: CampusSpace.xs),
                  Text(
                    listing.title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (other != null) ...[
                    const SizedBox(height: CampusSpace.xs),
                    Row(
                      children: [
                        const ExcludeSemantics(
                          child: Icon(Icons.person_outline, size: 20),
                        ),
                        const SizedBox(width: CampusSpace.xs),
                        Expanded(
                          child: Text(other, style: theme.textTheme.bodyLarge),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _cardColor(ColorScheme colors) =>
      Color.lerp(colors.surfaceContainer, colors.primary, .06)!;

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
        Text(l.confirmationCodeShowHint, textAlign: TextAlign.center),
        ConfirmationCodeDigits(digits: issued.code),
        Text(
          l.confirmationCodeCountdown(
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
    final busy = operation.isLoading;
    final retry = session.hasUnresolvedEntry && !busy;
    final canConfirm = !busy && !exhausted && _input.text.length == 6;
    if (!exhausted && !expired) {
      children.add(
        Card(
          margin: EdgeInsets.zero,
          color: _cardColor(Theme.of(context).colorScheme),
          child: Padding(
            padding: CampusSpace.page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l.confirmationCodePrompt,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: CampusSpace.xs),
                Text(l.confirmationCodeEnterHint, textAlign: TextAlign.center),
                const SizedBox(height: CampusSpace.lg),
                ConfirmationCodeField(
                  controller: _input,
                  focusNode: _focus,
                  readOnly: busy || retry,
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
          ),
        ),
      );
    }
    if (operation.error case final error?) children.add(_errorNotice(l, error));
    if (busy) children.add(const Center(child: CircularProgressIndicator()));
    if (expired) {
      footer.add(
        FilledButton(
          onPressed: () {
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
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, CampusGeometry.target + CampusSpace.sm),
            textStyle: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          onPressed: canConfirm ? () => unawaited(_confirm()) : null,
          child: Text(retry ? l.errorRetry : l.confirmationCodeCheck),
        ),
      );
    }
    if (!busy && !retry) {
      footer.add(
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, CampusGeometry.target + CampusSpace.sm),
            textStyle: Theme.of(context).textTheme.titleMedium,
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
          ),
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

  Widget _errorNotice(AppLocalizations l, Object error) {
    final notice = InlineNotice(
      tone: codeProblem(error) == ProblemCode.confirmationCodeExpired
          ? NoticeTone.warning
          : NoticeTone.error,
      message: codeFailureMessage(l, error),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (colors.brightness != Brightness.dark) return notice;
    return Theme(
      data: theme.copyWith(
        colorScheme: colors.copyWith(
          errorContainer: Color.lerp(
            colors.surfaceContainer,
            Color.lerp(colors.errorContainer, colors.error, .35),
            .75,
          ),
        ),
      ),
      child: notice,
    );
  }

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
