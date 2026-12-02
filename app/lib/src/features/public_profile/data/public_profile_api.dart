import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../domain/public_profile.dart';

part 'public_profile_api.g.dart';

/// Public profile reads and the profile privacy settings.
///
/// The privacy change takes an explicit idempotency key: the caller keeps it
/// while retrying the same change, so a repeat after a dropped connection is
/// applied once.
abstract interface class PublicProfileApi {
  Future<PublicProfile> getProfile(String userId);

  Future<DetailsPolicy> getDetailsPolicy(String userId);

  Future<DetailsPolicy> updateDetailsPolicy(
    String userId,
    DetailsPolicy policy, {
    required String idempotencyKey,
  });
}

/// [PublicProfileApi] over the generated OpenAPI client of the server.
class GeneratedPublicProfileApi implements PublicProfileApi {
  GeneratedPublicProfileApi(this._api);

  final CampusApi _api;

  @override
  Future<PublicProfile> getProfile(String userId) async =>
      PublicProfile.fromOutput(
        await _api.profile.getPublicProfile(userId: userId),
      );

  @override
  Future<DetailsPolicy> getDetailsPolicy(String userId) async =>
      detailsPolicyOf(
        (await _api.profile.getPrivacy(userId: userId)).detailsPolicy.toJson(),
      );

  @override
  Future<DetailsPolicy> updateDetailsPolicy(
    String userId,
    DetailsPolicy policy, {
    required String idempotencyKey,
  }) async => detailsPolicyOf(
    (await _api.profile.updatePrivacy(
      userId: userId,
      body: PrivacyInput(detailsPolicy: detailsPolicyInput(policy)),
      options: Options(headers: {idempotencyKeyHeader: idempotencyKey}),
    )).detailsPolicy.toJson(),
  );
}

@Riverpod(keepAlive: true)
PublicProfileApi publicProfileApi(Ref ref) =>
    GeneratedPublicProfileApi(ref.watch(campusApiProvider));
