import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/application/listings.dart';
import '../domain/qr_availability.dart';

typedef CodeFlow = ({
  String listingId,
  String interactionId,
  QrAction action,
  bool presenting,
});

final confirmationCodeProvider =
    NotifierProvider.family<ConfirmationCodeFlow, AsyncValue<void>, CodeFlow>(
      ConfirmationCodeFlow.new,
    );

final confirmationStopwatchProvider = Provider<Stopwatch Function()>(
  (_) => Stopwatch.new,
);

/// Retains in-memory mutation intents when a route is closed and reopened.
class ConfirmationCodeFlow extends Notifier<AsyncValue<void>> {
  ConfirmationCodeFlow(this.flow);

  final CodeFlow flow;
  String? _key;
  String? _pendingCode;
  CodeIssueOutput? _issued;
  bool _hasIssued = false;
  Timer? _expiry;
  Stopwatch? _elapsed;
  Duration _remainingAtReceipt = Duration.zero;
  CodeConfirmOutput? _result;

  String? get pendingCode => _pendingCode;
  bool get hasUnresolvedEntry =>
      _pendingCode != null && !_allowsCorrection(state.error);
  CodeIssueOutput? get issued => remaining > Duration.zero ? _issued : null;
  bool get hasIssued => _hasIssued;
  CodeConfirmOutput? get result => _result;

  Duration get remaining {
    final elapsed = _elapsed;
    return elapsed == null
        ? Duration.zero
        : _remainingAtReceipt - elapsed.elapsed;
  }

  @override
  AsyncValue<void> build() {
    ref.onDispose(() => _expiry?.cancel());
    ref.watch(authStatusProvider.select((status) => status.value));
    _key = null;
    _pendingCode = null;
    _issued = null;
    _hasIssued = false;
    _elapsed = null;
    _result = null;
    return const AsyncData(null);
  }

  Future<void> issue() => _send((api, options) async {
    // A replay may include the original server_time. Get a fresh sample
    // before displaying the code and track the countdown with elapsed time.
    final stopwatch = ref.read(confirmationStopwatchProvider);
    final issued = await api.confirmationCode.issueCode(
      listingId: flow.listingId,
      interactionId: flow.interactionId,
      body: CodeIssueInput(
        action: switch (flow.action) {
          QrAction.completion => ConfirmationAction.complete,
          QrAction.loanHandover => ConfirmationAction.loanHandover,
          QrAction.loanReturn => ConfirmationAction.loanReturn,
        },
      ),
      options: options,
    );
    final elapsed = stopwatch()..start();
    final sample = await api.serverTime.serverTime();
    final remaining =
        issued.expiresAt.difference(sample.now) - elapsed.elapsed ~/ 2;
    return () {
      _hasIssued = true;
      _issued = remaining > Duration.zero ? issued : null;
      _remainingAtReceipt = remaining;
      _elapsed = stopwatch()..start();
      _expiry?.cancel();
      _expiry = Timer(remaining, () => _issued = null);
    };
  });

  Future<void> confirm(String code) {
    if (state.isLoading) return Future.value();
    final submitted = _pendingCode ?? code;
    _pendingCode = submitted;
    return _send((api, options) async {
      final result = await api.confirmationCode.confirmCode(
        listingId: flow.listingId,
        interactionId: flow.interactionId,
        body: CodeConfirmInput(code: submitted),
        options: options,
      );
      return () {
        _result = result;
        invalidateInteractionLists(ref.invalidate);
      };
    });
  }

  Future<void> _send(
    Future<void Function()> Function(CampusApi api, Options options) request,
  ) async {
    if (state.isLoading) return;
    final key = _key ??= const Uuid().v7();
    state = const AsyncLoading();
    try {
      final apply = await request(
        ref.read(campusApiProvider),
        Options(headers: {idempotencyKeyHeader: key}),
      );
      if (!ref.mounted || _key != key) return;
      _key = null;
      _pendingCode = null;
      apply();
      state = const AsyncData(null);
    } on Object catch (error, stack) {
      if (!ref.mounted || _key != key) return;
      // A transport failure or 5xx leaves the outcome unresolved.
      final failure = ApiFailure.from(error);
      if (failure case ProblemFailure(:final status)
          when status >= 400 &&
              status < 500 &&
              status != 408 &&
              !_allowsCorrection(failure)) {
        _key = null;
        _pendingCode = null;
      }
      state = AsyncError(failure, stack);
    }
  }

  void edit() {
    if (!state.hasError || hasUnresolvedEntry) return;
    _key = null;
    _pendingCode = null;
    state = const AsyncData(null);
  }

  bool _allowsCorrection(Object? error) => switch (codeProblem(error)) {
    ProblemCode.confirmationCodeInvalid ||
    ProblemCode.confirmationCodeSameParticipant => true,
    _ => false,
  };
}

ProblemCode? codeProblem(Object? error) =>
    switch (error == null ? null : ApiFailure.from(error)) {
      ProblemFailure(:final code) => code,
      _ => null,
    };

String codeFailureMessage(
  AppLocalizations l,
  Object error,
) => switch (codeProblem(error)) {
  ProblemCode.confirmationCodeInvalid => l.confirmationCodeInvalid,
  ProblemCode.confirmationCodeExpired => l.confirmationCodeExpired,
  ProblemCode.confirmationCodeAttemptsExceeded =>
    l.confirmationCodeAttemptsExceeded,
  ProblemCode.confirmationCodeNotParticipant => l.qrScannerNotParticipant,
  ProblemCode.confirmationCodeSameParticipant => l.confirmationCodeOwn,
  ProblemCode.confirmationCodeNotAccepted => l.qrScannerNotAccepted,
  ProblemCode.confirmationCodeAlreadyCompleted => l.qrScannerAlreadyCompleted,
  ProblemCode.confirmationCodeUnavailable => l.confirmationCodeUnavailable,
  ProblemCode.confirmationCodeStageUnavailable => l.qrScannerStageUnavailable,
  _ => apiFailureMessage(l, error),
};
