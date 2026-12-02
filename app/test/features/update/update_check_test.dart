import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/api/client_update.dart';
import 'package:campus/src/features/update/application/update_check.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

class _PendingProbe extends FakeHttpAdapter {
  final answer = Completer<ResponseBody>();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    sent.add(SentRequest(options));
    return answer.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a pending check ignores duplicates and keeps a newer rejection',
    () async {
      final server = _PendingProbe();
      final container = ProviderContainer.test(
        overrides: apiOverrides(adapter: server),
      );
      container.listen(updateCheckProvider, (_, _) {});
      final gate = container.read(clientUpdateRequiredProvider.notifier)
        ..require('1.2.0');
      final check = container.read(updateCheckProvider.notifier);

      final pending = check.check();
      expect(container.read(updateCheckProvider), UpdateCheckStatus.checking);
      await check.check();
      gate.require('1.3.0');
      server.answer.complete(jsonBody(200, {'items': <Object?>[]}));
      await pending;

      expect(server.sent, hasLength(1));
      expect(container.read(clientUpdateRequiredProvider)?.minVersion, '1.3.0');
      expect(
        container.read(updateCheckProvider),
        UpdateCheckStatus.unsupported,
      );
    },
  );
}
