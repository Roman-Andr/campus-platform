import 'dart:async';
import 'dart:io';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/features/qr/application/offline_qr_meeting.dart';
import 'package:campus/src/features/qr/application/offline_qr_queue.dart';
import 'package:campus/src/features/qr/data/offline_qr_store.dart';
import 'package:campus/src/features/qr/domain/base64url.dart';
import 'package:campus/src/features/qr/domain/qr_action.dart';
import 'package:campus/src/features/qr/domain/qr_document.dart';
import 'package:campus/src/features/qr/domain/qr_signing.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'qr_widget_test.dart' show qrServer;

const offlineConfirmationId = '01890a5d-ac96-774b-bcce-b302099a8065';
const _owner = 'offline-test-session';
const _ids = (qrListingId, qrInteractionId);
const _endpoint =
    '/api/v1/listings/$qrListingId/interactions/$qrInteractionId/qr/offline';

Future<QrScanDocument> offlineDocument({
  String interactionId = qrInteractionId,
  String presenterId = qrOtherId,
  QrAction action = QrAction.loanReturn,
}) async {
  final key = await qrSigningKey();
  final payload = OfflineQrPayload(
    meeting: QrPayload(
      listingId: qrListingId,
      interactionId: interactionId,
      presenterId: presenterId,
      keyId: qrKeyId,
      issuedAt: DateTime.utc(2027, 1, 15, 12),
      nonce: qrNonce,
    ),
    confirmationId: offlineConfirmationId,
    action: action,
  );
  return signQrPayload(
    key: key,
    encodedPayload: base64UrlNoPadding(payload.bytes),
  );
}

class _Connectivity {
  _Connectivity(this.online);

  final changes = StreamController<bool>.broadcast();
  final bool online;

  Future<void> close() => changes.close();

  Stream<bool> get stream async* {
    yield online;
    yield* changes.stream;
  }
}

ProviderContainer _container(
  AppDatabase db,
  _Connectivity connectivity,
  FakeHttpAdapter adapter,
) {
  final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
    ..httpClientAdapter = adapter;
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      offlineQrOwnerProvider.overrideWith((ref) async => _owner),
      networkAvailabilityProvider.overrideWith((ref) => connectivity.stream),
      campusApiProvider.overrideWithValue(CampusApi(dio)),
    ],
  );
  startOfflineQrQueueRuntime(container);
  addTearDown(dio.close);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test(
    'reopens and retries one offline scan with the original request',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'campus-offline-qr-test-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/queue.sqlite');
      final document = await offlineDocument();
      final payload = document.offlinePayload!;
      final offline = _Connectivity(false);
      addTearDown(offline.close);
      final first = AppDatabase(NativeDatabase(file));
      final noNetwork = FakeHttpAdapter();
      final initialSession = _container(first, offline, noNetwork);
      final firstQueue = initialSession.read(offlineQrQueueProvider);
      await initialSession.read(offlineQrOwnerProvider.future);
      await initialSession.read(networkAvailabilityProvider.future);
      await firstQueue.enqueue(document, payload);
      await firstQueue.enqueue(document, payload);
      final differentCode = await offlineDocument(action: QrAction.completion);
      await expectLater(
        firstQueue.enqueue(differentCode, differentCode.offlinePayload!),
        throwsA(isA<OfflineQrConfirmationConflict>()),
      );
      final original = (await OfflineQrStore(first).pending(_owner)).single;
      expect(noNetwork.sent, isEmpty);
      expect(original.toString().contains(document.signature), isFalse);
      expect(original.toString().contains(document.payload), isFalse);
      initialSession.dispose();
      await first.close();

      final reopened = AppDatabase(NativeDatabase(file));
      addTearDown(reopened.close);
      final store = OfflineQrStore(reopened);
      expect(await store.pending('another-session'), isEmpty);
      expect(
        (await store.pending(_owner)).single.idempotencyKey,
        original.idempotencyKey,
      );

      final network = _Connectivity(true);
      addTearDown(network.close);
      final lostResponse = Completer<void>();
      var attempts = 0;
      final adapter = FakeHttpAdapter()
        ..route((options) {
          if (options.path != _endpoint) return jsonBody(404);
          attempts++;
          if (attempts == 1) {
            lostResponse.complete();
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            );
          }
          return problemBody(409, 'qr_already_confirmed');
        });
      final restarted = _container(reopened, network, adapter);
      addTearDown(restarted.dispose);
      await restarted.read(networkAvailabilityProvider.future);
      restarted.read(offlineQrQueueProvider).kick();
      await lostResponse.future.timeout(const Duration(seconds: 5));
      expect((await store.pending(_owner)).single.outcome, isNull);
      final disconnected = Completer<void>();
      final subscription = restarted.listen(networkAvailabilityProvider, (
        _,
        next,
      ) {
        if (next.asData?.value == false && !disconnected.isCompleted) {
          disconnected.complete();
        }
      });
      network.changes.add(false);
      await disconnected.future.timeout(const Duration(seconds: 5));
      subscription.close();
      network.changes.add(true);
      final completed = await store
          .watch(_owner, _ids)
          .firstWhere((rows) => rows.single.outcome != null)
          .timeout(const Duration(seconds: 5));
      expect(attempts, 2);
      expect(completed.single.outcome, OfflineQrOutcome.alreadyConfirmed.name);
      expect(completed.single.document, isNull);
      expect(await store.pending(_owner), isEmpty);
      for (final request in adapter.sent.where((r) => r.path == _endpoint)) {
        expect(request.headers[idempotencyKeyHeader], original.idempotencyKey);
        final body = request.json;
        expect(body.keys, unorderedEquals(['payload', 'signature']));
        expect(body['payload'] == document.payload, isTrue);
        expect(body['signature'] == document.signature, isTrue);
      }
    },
  );

  test(
    'retains server-authorized meeting context when the network drops',
    () async {
      final db = createTestDatabase();
      final adapter = qrServer(
        serverNow: () => DateTime.utc(2027, 1, 15, 12),
        participation: () => qrParticipationJson(kind: 'loan'),
      );
      final container = ProviderContainer.test(
        overrides: [
          ...apiOverrides(adapter: adapter, secure: signedInStorage),
          appDatabaseProvider.overrideWithValue(db),
          offlineQrOwnerProvider.overrideWith((ref) async => _owner),
        ],
      );
      await container.read(authStatusProvider.future);
      await container.read(offlineQrOwnerProvider.future);
      final provider = offlineQrMeetingProvider(_ids);
      container.listen(provider, (_, _) {});
      final online = await container.read(provider.future);
      expect(online!.title, isNotEmpty);
      expect(online.otherId, qrOtherId);
      final reads = adapter.sent.length;

      container.read(networkStatusProvider.notifier).unreachable();
      final offline = await container.read(provider.future);
      expect(offline!.title, online.title);
      expect(offline.otherId, online.otherId);
      expect(offline.actions, online.actions);
      expect(adapter.sent, hasLength(reads));
    },
  );

  for (final (status, code) in [
    (403, 'qr_not_participant'),
    (409, 'qr_expired'),
    (409, 'qr_key_invalid'),
    (409, 'qr_signature_invalid'),
    (200, null),
  ]) {
    test(
      'records the server outcome ${code ?? status} and clears request data',
      () async {
        final adapter = FakeHttpAdapter()
          ..route((options) {
            if (options.path != _endpoint) return jsonBody(404);
            return code == null
                ? jsonBody(status, {
                    ...qrScanOutputJson(),
                    'confirmation_id': offlineConfirmationId,
                  })
                : problemBody(status, code);
          });
        final db = AppDatabase(NativeDatabase.memory());
        final network = _Connectivity(true);
        final container = _container(db, network, adapter);
        addTearDown(network.close);
        addTearDown(db.close);
        addTearDown(container.dispose);
        final queue = container.read(offlineQrQueueProvider);
        await container.read(offlineQrOwnerProvider.future);
        final document = await offlineDocument();
        await queue.enqueue(document, document.offlinePayload!);
        final result = await OfflineQrStore(db)
            .watch(_owner, _ids)
            .firstWhere((rows) => rows.single.outcome != null)
            .timeout(const Duration(seconds: 5));
        expect(
          result.single.outcome,
          code == null
              ? OfflineQrOutcome.confirmed.name
              : OfflineQrOutcome.rejected.name,
        );
        expect(result.single.problemCode, code);
        expect(result.single.document, isNull);
        expect(adapter.sent.where((r) => r.path == _endpoint), hasLength(1));
      },
    );
  }
}
