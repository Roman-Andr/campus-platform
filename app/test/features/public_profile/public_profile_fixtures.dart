import 'package:campus/src/core/api/api_failure.dart';
import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';

const otherUserId = '01890a5d-ac96-774b-bcce-b302099a8070';

/// A full profile whose details the reader may see.
PublicProfile fullProfile() => const PublicProfile(
  id: otherUserId,
  firstName: 'Мария',
  lastName: 'Петрова',
  accountKind: AccountKind.student,
  limited: false,
  rating: 4.62,
  ratingCount: 7,
  canSkills: ['Guitar'],
  counters: ProfileCounters(
    completedInteractions: 12,
    noShows: 1,
    cancelledAfterAcceptance: 2,
    lateCancellations: 3,
  ),
  tags: [(code: 'punctual', count: 5)],
  details: ProfileDetails(
    city: 'Moscow',
    faculty: 'Economics',
    dormitory: 'Dubki',
    course: 2,
  ),
);

/// The same profile with the details hidden by the owner's settings.
PublicProfile hiddenProfile() => const PublicProfile(
  id: otherUserId,
  firstName: 'Мария',
  lastName: 'Петрова',
  accountKind: AccountKind.employee,
  limited: false,
  ratingCount: 2,
  counters: ProfileCounters(
    completedInteractions: 0,
    noShows: 0,
    cancelledAfterAcceptance: 0,
    lateCancellations: 0,
  ),
  detailsHidden: true,
);

/// A graduate: only the name, the type label, the rating and reviews.
PublicProfile graduateProfile() => const PublicProfile(
  id: otherUserId,
  firstName: 'Олег',
  lastName: 'Смирнов',
  accountKind: AccountKind.alumni,
  limited: true,
  rating: 4.9,
  ratingCount: 10,
);

ProblemFailure forbidden() => const ProblemFailure(
  Problem(
    type: 'urn:problem:campus:forbidden',
    title: 'Forbidden',
    status: 403,
    code: ProblemCode.forbidden,
  ),
);

/// An in-memory server of public profiles and the details policy.
class FakePublicProfileApi implements PublicProfileApi {
  PublicProfile profile = fullProfile();
  DetailsPolicy policy = DetailsPolicy.students;
  Object? updateError;
  Object? readError;
  final updateCalls = <({String userId, DetailsPolicy policy, String key})>[];
  final profileCalls = <String>[];

  @override
  Future<PublicProfile> getProfile(String userId) async {
    profileCalls.add(userId);
    if (readError case final error?) throw error;
    return profile;
  }

  @override
  Future<DetailsPolicy> getDetailsPolicy(String userId) async => policy;

  @override
  Future<DetailsPolicy> updateDetailsPolicy(
    String userId,
    DetailsPolicy policy, {
    required String idempotencyKey,
  }) async {
    updateCalls.add((userId: userId, policy: policy, key: idempotencyKey));
    final error = updateError;
    if (error != null) throw error;
    this.policy = policy;
    return policy;
  }
}
