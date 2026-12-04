import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/database/offline_snapshot.dart';

part 'purchase.g.dart';

// Expected API errors must reach the card at once: a repeated join could hide
// the fact that the free volume changed while the form was open.
Duration? purchaseRetry(int retryCount, Object error) => null;

/// The account's accepted share of [listingId]; null when it holds none.
///
/// A 404 is the normal answer for a non-participant, not an error.
@Riverpod(retry: purchaseRetry)
Future<PurchaseShareOutput?> myPurchaseShare(Ref ref, String listingId) async {
  try {
    final api = ref.watch(campusApiProvider).listings;
    return await offlineSnapshot<PurchaseShareOutput>(
      ref,
      'purchase-share/$listingId',
      fetch: () => api.myPurchaseShare(listingId: listingId),
      decode: PurchaseShareOutput.fromJson,
      encode: (share) => share.toJson(),
    );
  } on Object catch (error) {
    if (ApiFailure.from(error) case ProblemFailure(status: 404)) return null;
    rethrow;
  }
}

/// Every accepted share with its amount; the organiser sees the composition.
@Riverpod(retry: purchaseRetry)
Future<PurchaseComposition> purchaseComposition(Ref ref, String listingId) =>
    ref
        .watch(campusApiProvider)
        .listings
        .purchaseComposition(listingId: listingId);

/// Refreshes at the server's eligibility boundaries. A timer only triggers
/// a read: only a fresh response can enable the dispute indicator.
final purchasePaymentProvider = FutureProvider.autoDispose
    .family<PaymentStateOutput?, (String, String?)>((ref, ids) async {
      final api = ref.watch(campusApiProvider).listings;
      final (listingId, shareId) = ids;
      final PaymentStateOutput state;
      try {
        state = shareId == null
            ? await api.myPaymentState(listingId: listingId)
            : await api.sharePaymentState(
                listingId: listingId,
                interactionId: shareId,
              );
      } on Object catch (error) {
        if ((shareId, ApiFailure.from(error)) case (
          null,
          ProblemFailure(status: 404),
        )) {
          return null;
        }
        rethrow;
      }
      if (ref.mounted &&
          shareId == null &&
          state.status.toJson() == 'claimed') {
        final boundary = state.canDispute
            ? state.disputeClosesAt?.add(const Duration(milliseconds: 1))
            : state.disputeAvailableAt;
        if (boundary != null && boundary.isAfter(state.serverTime)) {
          final timer = Timer(
            boundary.difference(state.serverTime),
            ref.invalidateSelf,
          );
          ref.onDispose(timer.cancel);
        }
      }
      return state;
    }, retry: purchaseRetry);

/// One price change and the participant's current server-side permission.
class PurchasePriceChange {
  const PurchasePriceChange({
    required this.reason,
    required this.until,
    required this.canLeave,
    required this.serverNow,
  });

  final String reason;
  final DateTime until;
  final bool canLeave;
  final DateTime Function() serverNow;

  Duration get remaining => until.difference(serverNow());
}

final purchasePriceChangeProvider = FutureProvider.autoDispose
    .family<PurchasePriceChange?, (String, String)>((ref, ids) async {
      final api = ref.watch(campusApiProvider);
      EventOutput? change;
      String? cursor;
      do {
        final page = await api.listings.listingEvents(
          listingId: ids.$1,
          cursor: cursor,
        );
        for (final event in page.items) {
          if (event.action == 'purchase_price_changed') change = event;
        }
        cursor = page.nextPage;
      } while (cursor != null && ref.mounted);
      final reason = change?.reason;
      final deadline = change?.details?['withdrawal_until'];
      final until = deadline is String ? DateTime.tryParse(deadline) : null;
      if (reason == null || until == null || !ref.mounted) return null;
      final preview = await api.listings.interactionCancellationPreview(
        listingId: ids.$1,
        interactionId: ids.$2,
      );
      final time = await api.serverTime.serverTime();
      final elapsed = clock.stopwatch()..start();
      return PurchasePriceChange(
        reason: reason,
        until: until,
        canLeave:
            preview.allowed && !preview.requiresApproval && !preview.late2,
        serverNow: () => time.now.add(elapsed.elapsed),
      );
    }, retry: purchaseRetry);
