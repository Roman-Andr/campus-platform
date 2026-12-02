import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/auth/auth_session.dart';
import '../../profile/application/my_profile.dart';
import '../data/public_profile_api.dart';
import '../domain/public_profile.dart';

part 'public_profile.g.dart';

// The HTTP transport already retries transient failures. Expected API errors
// must reach the UI immediately, with an explicit retry action.
Duration? publicProfileRetry(int retryCount, Object error) => null;

/// The profile of [userId] as the server shows it to the signed-in user.
///
/// Loaded on every opening: what the reader may see depends on the owner's
/// settings and on their shared interactions, both of which change.
@Riverpod(retry: publicProfileRetry)
Future<PublicProfile> publicProfile(Ref ref, String userId) {
  ref.watch(authStatusProvider.select((value) => value.value));
  return ref.read(publicProfileApiProvider).getProfile(userId);
}

/// Who sees the dormitory, faculty and course of the signed-in user.
///
/// Read from the server on every opening, so a change made on another device
/// is shown here too.
@Riverpod(retry: publicProfileRetry)
class DetailsPolicyController extends _$DetailsPolicyController {
  String? _owner;

  @override
  Future<DetailsPolicy> build() async {
    _owner = null;
    final user = await ref.watch(myProfileProvider.future);
    if (user == null) return DetailsPolicy.students;
    final policy = await ref
        .read(publicProfileApiProvider)
        .getDetailsPolicy(user.id);
    _owner = user.id;
    return policy;
  }

  /// Saves [policy] and returns the value stored by the server.
  ///
  /// The caller keeps [idempotencyKey] while retrying the same change. A
  /// response that arrives after an account switch is not shown to the
  /// next account.
  Future<DetailsPolicy> set(
    DetailsPolicy policy, {
    required String idempotencyKey,
  }) async {
    final owner = _owner ?? (await ref.read(myProfileProvider.future))?.id;
    if (owner == null) return policy;
    final saved = await ref
        .read(publicProfileApiProvider)
        .updateDetailsPolicy(owner, policy, idempotencyKey: idempotencyKey);
    if (ref.mounted && _owner == owner) state = AsyncData(saved);
    return saved;
  }
}
