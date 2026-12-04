import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';
import 'network_status.dart';

const _probeInterval = Duration(
  seconds: int.fromEnvironment(
    'CAMPUS_OFFLINE_PROBE_SECONDS',
    defaultValue: 10,
  ),
);

/// Connectivity events cover a device going offline. The health check also
/// detects an API coming back while the device stayed on the same network.
final networkRecoveryProvider = Provider<void>((ref) {
  Timer? timer;
  CancelToken? probe;

  void schedule() {
    timer?.cancel();
    if (probe != null ||
        ref.read(networkStatusProvider) ||
        ref.read(networkAvailabilityProvider).value == false) {
      return;
    }
    timer = Timer(_probeInterval, () async {
      final token = probe = CancelToken();
      try {
        await ref.read(campusApiProvider).system.getHealth(cancelToken: token);
      } catch (_) {
        // The transport updates network status when the API responds.
      } finally {
        probe = null;
        if (ref.mounted) schedule();
      }
    });
  }

  ref.listen(networkStatusProvider, (_, _) => schedule());
  ref.listen(networkAvailabilityProvider, (_, next) {
    if (next.value == false) probe?.cancel();
    schedule();
  });
  ref.onDispose(() {
    timer?.cancel();
    probe?.cancel();
  });
  schedule();
});
