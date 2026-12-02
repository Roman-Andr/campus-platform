import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/client_update.dart';

enum UpdateCheckStatus { idle, checking, unsupported, offline, failed }

final updateCheckProvider =
    NotifierProvider.autoDispose<UpdateCheck, UpdateCheckStatus>(
      UpdateCheck.new,
    );

class UpdateCheck extends Notifier<UpdateCheckStatus> {
  late CancelToken _cancel;

  @override
  UpdateCheckStatus build() {
    final cancel = _cancel = CancelToken();
    ref.onDispose(cancel.cancel);
    return UpdateCheckStatus.idle;
  }

  Future<void> check() async {
    final rejected = ref.read(clientUpdateRequiredProvider);
    if (rejected == null || state == UpdateCheckStatus.checking) return;
    state = UpdateCheckStatus.checking;
    try {
      await checkInstalledClientVersion(ref, _cancel);
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = switch (ApiFailure.from(error)) {
        UpdateRequiredFailure(:final minVersion) => _stillUnsupported(
          rejected,
          minVersion,
        ),
        NetworkFailure() => UpdateCheckStatus.offline,
        _ => UpdateCheckStatus.failed,
      };
      return;
    }
    if (!ref.mounted) return;
    final cleared = ref
        .read(clientUpdateRequiredProvider.notifier)
        .confirmSupport(rejected);
    state = cleared ? UpdateCheckStatus.idle : UpdateCheckStatus.unsupported;
  }

  UpdateCheckStatus _stillUnsupported(ClientUpdate rejected, String? minimum) {
    if (minimum != null &&
        identical(ref.read(clientUpdateRequiredProvider), rejected)) {
      ref.read(clientUpdateRequiredProvider.notifier).require(minimum);
    }
    return UpdateCheckStatus.unsupported;
  }
}
