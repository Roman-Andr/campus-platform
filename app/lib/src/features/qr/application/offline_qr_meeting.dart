import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../listings/application/listings.dart';
import '../../listings/application/meeting.dart';
import '../../listings/domain/loan.dart';
import '../../profile/application/my_profile.dart';
import '../data/offline_qr_store.dart';
import '../domain/base64url.dart';
import '../domain/qr_availability.dart';
import '../domain/qr_document.dart';
import '../domain/qr_signing.dart';
import 'offline_qr_queue.dart';
import 'qr_providers.dart';

/// The last server-authorized meeting context for a local session.
class OfflineQrMeeting {
  const OfflineQrMeeting({
    required this.viewerId,
    required this.otherId,
    required this.title,
    required this.timezone,
    required this.actions,
    this.preparation,
  });

  factory OfflineQrMeeting.decode(String value) {
    final json = jsonDecode(value) as Map<String, Object?>;
    return OfflineQrMeeting(
      viewerId: json['viewer'] as String,
      otherId: json['other'] as String,
      title: json['title'] as String,
      timezone: json['timezone'] as String,
      actions: (json['actions'] as List)
          .map((value) => QrAction.values.byName(value as String))
          .toList(),
    );
  }

  final String viewerId;
  final String otherId;
  final String title;
  final String timezone;
  final List<QrAction> actions;
  final OfflineQrPreparation? preparation;

  String encode() => jsonEncode({
    'viewer': viewerId,
    'other': otherId,
    'title': title,
    'timezone': timezone,
    'actions': actions.map((action) => action.name).toList(),
  });

  OfflineQrMeeting withPreparation(OfflineQrPreparation? value) =>
      OfflineQrMeeting(
        viewerId: viewerId,
        otherId: otherId,
        title: title,
        timezone: timezone,
        actions: actions,
        preparation: value,
      );
}

class OfflineQrPreparation {
  const OfflineQrPreparation({
    required this.keyId,
    required this.offset,
    required this.ttl,
  });

  factory OfflineQrPreparation.fromJson(Map<String, Object?> json) =>
      OfflineQrPreparation(
        keyId: json['key'] as String,
        offset: Duration(microseconds: json['offset'] as int),
        ttl: Duration(seconds: json['ttl'] as int),
      );

  final String keyId;
  final Duration offset;
  final Duration ttl;

  Map<String, Object?> toJson() => {
    'key': keyId,
    'offset': offset.inMicroseconds,
    'ttl': ttl.inSeconds,
  };

  DateTime serverNow(DateTime deviceNow) => deviceNow.toUtc().add(offset);
}

class OfflineQrAccessDenied implements Exception {
  const OfflineQrAccessDenied();
}

class OfflineQrPreparationRequired implements Exception {
  const OfflineQrPreparationRequired();
}

final offlineQrMeetingProvider = FutureProvider.autoDispose
    .family<OfflineQrMeeting?, (String, String)>((ref, ids) async {
      final owner = ref.watch(offlineQrOwnerProvider).asData?.value;
      if (owner == null) return null;
      final online = ref.watch(networkStatusProvider);
      final store = ref.watch(offlineQrStoreProvider);
      final (cached, calibration) = await (
        store.loadMeeting(owner, ids),
        store.loadPreparation(owner),
      ).wait;
      final preparation = calibration == null
          ? null
          : OfflineQrPreparation.fromJson(
              jsonDecode(calibration) as Map<String, Object?>,
            );
      final saved = cached == null
          ? null
          : OfflineQrMeeting.decode(cached).withPreparation(preparation);
      if (!online || !ref.mounted) return saved;

      final listing = ref.watch(listingProvider(ids.$1).future);
      final interaction = ref.watch(meetingInteractionProvider(ids).future);
      final profile = ref.watch(myProfileProvider.future);
      try {
        final (item, target, me) = await (interaction, listing, profile).wait;
        if (me == null ||
            (me.id != target.authorId && me.id != item.participantId)) {
          if (ref.mounted) await store.removeMeeting(owner, ids);
          throw const OfflineQrAccessDenied();
        }
        final fresh = OfflineQrMeeting(
          viewerId: me.id,
          otherId: me.id == target.authorId
              ? item.participantId
              : target.authorId,
          title: target.title,
          timezone: target.cityTimezone,
          actions: [
            for (final action in QrAction.values)
              if (qrInteractionState(target.kind, item, action: action) ==
                      QrInteractionState.available ||
                  // The return also records an unconfirmed handover.
                  (action == QrAction.loanReturn &&
                      target.kind == loanKind &&
                      item.status == InteractionStatus.accepted &&
                      item.stage == null))
                action,
          ],
          preparation: preparation,
        );
        if (ref.mounted) await store.saveMeeting(owner, ids, fresh.encode());
        return fresh;
      } on ParallelWaitError<
        (InteractionOutput?, ListingOutput?, UserOutput?),
        (
          AsyncError<InteractionOutput>?,
          AsyncError<ListingOutput>?,
          AsyncError<UserOutput?>?,
        )
      > catch (error) {
        final (item, listing, profile) = error.errors;
        final errors = [item, listing, profile].nonNulls.map((e) => e.error);
        for (final error in errors) {
          final failure = ApiFailure.from(error);
          if (failure is NetworkFailure) continue;
          if (ref.mounted &&
              (error is MeetingUnavailable ||
                  failure is ProblemFailure &&
                      const {403, 404}.contains(failure.status))) {
            await store.removeMeeting(owner, ids);
          }
          throw error;
        }
        return saved;
      }
    }, retry: listingRetry);

final offlineQrSavedMeetingsProvider =
    StreamProvider.autoDispose<Map<(String, String), OfflineQrMeeting>>((ref) {
      final owner = ref.watch(offlineQrOwnerProvider).asData?.value;
      if (owner == null) return Stream.value(const {});
      return ref.watch(offlineQrStoreProvider).watchMeetings(owner).map((rows) {
        return {
          for (final (ids, value) in rows) ids: OfflineQrMeeting.decode(value),
        };
      });
    });

final offlineQrScannedMeetingsProvider =
    StreamProvider.autoDispose<List<(String, String)>>((ref) {
      final owner = ref.watch(offlineQrOwnerProvider).asData?.value;
      if (owner == null) return Stream.value(const []);
      return ref.watch(offlineQrStoreProvider).watchScannedMeetings(owner);
    });

/// Registers through the same manager as the online QR and keeps a server
/// clock sample for issuing v2 codes without a request.
Future<void> prepareOfflineQr(
  WidgetRef ref,
  (String, String) ids,
  OfflineQrMeeting meeting,
) async {
  final owner = ref.read(offlineQrOwnerProvider).asData?.value;
  if (owner == null || meeting.actions.isEmpty) {
    throw const OfflineQrAccessDenied();
  }
  final keys = ref.read(deviceKeyManagerProvider);
  final timeApi = ref.read(campusApiProvider).serverTime;
  final store = ref.read(offlineQrStoreProvider);
  final key = await keys.ensure();
  final time = await timeApi.serverTime();
  // Anchor to receipt. A midpoint estimate could put a code in the future,
  // which v2 rejects even for a small skew.
  final preparation = OfflineQrPreparation(
    keyId: key.keyId,
    offset: time.now.difference(clock.now()),
    ttl: Duration(seconds: time.qrOfflineTtl),
  );
  if (!ref.context.mounted ||
      ref.read(offlineQrOwnerProvider).asData?.value != owner) {
    return;
  }
  await store.savePreparation(owner, jsonEncode(preparation.toJson()));
  if (ref.context.mounted) ref.invalidate(offlineQrMeetingProvider(ids));
}

Future<(QrScanDocument, DateTime, DateTime)> createOfflineQr(
  WidgetRef ref,
  (String, String) ids,
  OfflineQrMeeting meeting,
  QrAction action,
) async {
  final preparation = meeting.preparation;
  if (preparation == null || !meeting.actions.contains(action)) {
    throw const OfflineQrPreparationRequired();
  }
  final key = await ref.read(deviceKeyManagerProvider).registeredKey();
  if (key == null || key.keyId != preparation.keyId) {
    throw const OfflineQrPreparationRequired();
  }
  final now = clock.now();
  final payload = OfflineQrPayload(
    meeting: QrPayload(
      listingId: ids.$1,
      interactionId: ids.$2,
      presenterId: meeting.viewerId,
      keyId: key.keyId,
      issuedAt: preparation.serverNow(now),
      nonce: const Uuid().v7(),
    ),
    confirmationId: const Uuid().v7(),
    action: action,
  );
  final document = await signQrPayload(
    key: key,
    encodedPayload: base64UrlNoPadding(payload.bytes),
  );
  return (
    document,
    now.add(preparation.ttl),
    payload.meeting.issuedAt.add(preparation.ttl),
  );
}
