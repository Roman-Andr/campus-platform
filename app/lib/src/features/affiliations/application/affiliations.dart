import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/application/qr_providers.dart';
import '../../qr/domain/qr_document.dart';
import '../../qr/domain/qr_signing.dart';
import '../domain/affiliation.dart';

final affiliationQrProvider = FutureProvider.autoDispose
    .family<QrScanDocument, AreaKind>((ref, kind) async {
      final keys = ref.watch(deviceKeyManagerProvider);
      final api = ref.watch(campusApiProvider).affiliations;
      final key = await keys.ensure();
      final elapsed = Stopwatch()..start();
      final code = await api.getAffiliationCode(kind: kind);
      final claims = affiliationPayload(code.payload);
      final issuedAt = claims['issued_at'];
      if (issuedAt is! String || claims['key_id'] != key.keyId) {
        throw const FormatException('Invalid affiliation code response');
      }
      final lifetime = code.expiresAt.difference(DateTime.parse(issuedAt));
      final document = await signQrPayload(
        key: key,
        encodedPayload: code.payload,
      );
      final remaining = lifetime - elapsed.elapsed;
      if (remaining <= Duration.zero) throw const ExpiredAffiliationCode();
      if (ref.mounted) {
        final timer = Timer(remaining, ref.invalidateSelf);
        ref.onDispose(timer.cancel);
      }
      return document;
    }, retry: (_, _) => null);

class ExpiredAffiliationCode implements Exception {
  const ExpiredAffiliationCode();
}

final headmanAffiliationsProvider = FutureProvider.autoDispose
    .family<List<AffiliationSummary>, String>((ref, userId) async {
      final viewer = ref.watch(myProfileProvider).value;
      if (viewer == null ||
          viewer.id == userId ||
          !viewer.canVerifyAffiliations) {
        return const [];
      }
      return ref
          .watch(campusApiProvider)
          .affiliations
          .headmanUserAffiliations(userId: userId);
    }, retry: (_, _) => null);

typedef AffiliationScope = ({AreaKind kind, String areaId});

final affiliationMembersProvider = AsyncNotifierProvider.autoDispose
    .family<AffiliationMembers, PageAffiliationMember, AffiliationScope>(
      AffiliationMembers.new,
      retry: (_, _) => null,
    );

class AffiliationMembers extends AsyncNotifier<PageAffiliationMember> {
  AffiliationMembers(this.scope);

  final AffiliationScope scope;

  @override
  Future<PageAffiliationMember> build() => ref
      .watch(campusApiProvider)
      .affiliations
      .listAffiliationMembers(kind: scope.kind, areaId: scope.areaId);

  Future<void> more() async {
    final current = state.value;
    final cursor = current?.nextPage;
    if (current == null || cursor == null || state.isLoading) return;
    final next = await ref
        .read(campusApiProvider)
        .affiliations
        .listAffiliationMembers(
          kind: scope.kind,
          areaId: scope.areaId,
          cursor: cursor,
        );
    if (!ref.mounted || state.isLoading || state.value != current) return;
    state = AsyncData(
      PageAffiliationMember(
        items: {
          for (final item in [...current.items, ...next.items]) item.id: item,
        }.values.toList(),
        nextPage: next.nextPage,
      ),
    );
  }
}
