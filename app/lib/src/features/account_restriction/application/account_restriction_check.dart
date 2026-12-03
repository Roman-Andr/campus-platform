import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/realtime/realtime_failure.dart';
import '../../../core/realtime/realtime_service.dart';

final accountRestrictionCheckProvider =
    NotifierProvider<AccountRestrictionCheck, RestrictionCheckStatus>(
      AccountRestrictionCheck.new,
    );

class RestrictionCheckStatus {
  const RestrictionCheckStatus({
    this.checking = false,
    this.requiresVerification = false,
    this.failure,
  });

  final bool checking;
  final bool requiresVerification;
  final ApiFailure? failure;
}

/// Revalidates a known restriction using the API. A realtime authorization
/// failure also checks whether the active session was revoked.
class AccountRestrictionCheck extends Notifier<RestrictionCheckStatus> {
  CancelToken? _pending;

  @override
  RestrictionCheckStatus build() {
    Timer? expiry;
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(check()));
    ref.onDispose(() {
      lifecycle.dispose();
      expiry?.cancel();
      _pending?.cancel();
    });
    ref.listen(accountRestrictionProvider.select((value) => value?.endsAt), (
      _,
      endsAt,
    ) {
      expiry?.cancel();
      final remaining = endsAt?.difference(clock.now());
      if (remaining != null && remaining > Duration.zero) {
        expiry = Timer(remaining, _recheckRestricted);
      }
    }, fireImmediately: true);
    ref.listen(networkStatusProvider, (before, after) {
      if (before == false && after) unawaited(check());
    });
    ref.listen(realtimeServiceProvider.select((value) => value.failure?.kind), (
      _,
      next,
    ) {
      if (next == RealtimeFailureKind.unauthorized) {
        unawaited(check(verifySession: true));
      }
    });
    ref.listen(authStatusProvider, (previous, next) {
      final wasSignedIn = previous?.value == AuthenticationStatus.authenticated;
      final signedIn = next.value == AuthenticationStatus.authenticated;
      if (wasSignedIn == signedIn) return;
      if (signedIn) {
        scheduleMicrotask(_recheckRestricted);
      } else {
        _pending?.cancel();
        _pending = null;
        state = const RestrictionCheckStatus();
      }
    }, fireImmediately: true);
    return const RestrictionCheckStatus();
  }

  void _recheckRestricted() {
    if (ref.mounted &&
        (state.requiresVerification ||
            ref.read(accountRestrictionProvider) != null)) {
      unawaited(check());
    }
  }

  Future<void> check({bool verifySession = false}) async {
    if (ref.read(authStatusProvider).value !=
        AuthenticationStatus.authenticated) {
      return;
    }
    final requiresVerification = verifySession || state.requiresVerification;
    if (_pending != null) {
      if (verifySession && !state.requiresVerification) {
        state = const RestrictionCheckStatus(
          checking: true,
          requiresVerification: true,
        );
      }
      return;
    }
    final request = _pending = CancelToken();
    final session = ref.read(authSessionProvider);
    final storage = ref.read(authStorageProvider);
    final profile = ref.read(campusApiProvider).profile;
    final restriction = ref.read(accountRestrictionProvider);
    state = RestrictionCheckStatus(
      checking: true,
      requiresVerification: requiresVerification,
    );
    try {
      final token = await session.token;
      if (token == null || request.isCancelled) return;
      try {
        await profile.getMe(
          cancelToken: request,
          options: Options(extra: {skipConsentGateExtra: true}),
        );
      } on DioException catch (error) {
        switch (ApiFailure.from(error)) {
          case ProblemFailure(code: ProblemCode.accountBlocked):
            if (!request.isCancelled) {
              state = RestrictionCheckStatus(
                requiresVerification:
                    state.requiresVerification &&
                    ref.read(accountRestrictionProvider) == null,
              );
            }
            return;
          case ProblemFailure(code: ProblemCode.consentRequired):
            // Access is checked before consent on the server.
            break;
          default:
            rethrow;
        }
      }
      final current = await session.token;
      if (current != null &&
          identical(current.sessionIdentity, token.sessionIdentity) &&
          !request.isCancelled &&
          restriction != null &&
          identical(ref.read(accountRestrictionProvider), restriction)) {
        await storage.rememberRestriction(current, null);
      }
      if (!request.isCancelled) state = const RestrictionCheckStatus();
    } on Object catch (error) {
      if (!request.isCancelled) {
        state = RestrictionCheckStatus(
          requiresVerification: state.requiresVerification,
          failure: ApiFailure.from(error),
        );
      }
    } finally {
      if (identical(_pending, request)) _pending = null;
    }
  }
}
