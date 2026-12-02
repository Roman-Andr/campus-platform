import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';

/// The rating and counters authorized by the server for this viewer.
final profileReputationProvider = FutureProvider.autoDispose
    .family<ProfileReputationOutput, String>((ref, userId) {
      ref.watch(authStatusProvider.select((status) => status.value));
      ref.listen(networkAvailabilityProvider, (previous, next) {
        if (previous?.value == false && next.value == true) {
          ref.invalidateSelf();
        }
      });
      return ref
          .watch(campusApiProvider)
          .reputation
          .readProfileReputation(userId: userId);
    }, retry: (_, _) => null);
