import '../../../core/api/generated/campus_api.dart';

/// The type label of an account, as the server reports it.
enum AccountKind { student, employee, alumni, formerEmployee }

/// Reads the account type of a public profile; unknown values are students.
AccountKind accountKindOf(String value) => switch (value) {
  'employee' => AccountKind.employee,
  'alumni' => AccountKind.alumni,
  'former_employee' => AccountKind.formerEmployee,
  _ => AccountKind.student,
};

/// Who sees the dormitory, faculty and course of the signed-in user's public
/// profile.
enum DetailsPolicy {
  /// Every student; employees and graduates after an accepted interaction.
  students,

  /// Only the other side of an interaction accepted by the listing author.
  related,
}

/// Reads a policy value of the server; unknown values fall back to the
/// default.
DetailsPolicy detailsPolicyOf(String value) =>
    value == DetailsPolicy.related.name
    ? DetailsPolicy.related
    : DetailsPolicy.students;

/// The request body value for [policy].
PrivacyInputDetailsPolicy detailsPolicyInput(DetailsPolicy policy) =>
    switch (policy) {
      DetailsPolicy.students => PrivacyInputDetailsPolicy.students,
      DetailsPolicy.related => PrivacyInputDetailsPolicy.related,
    };

/// The counters of a full profile; a limited profile has none.
class ProfileCounters {
  const ProfileCounters({
    required this.completedInteractions,
    required this.noShows,
    required this.cancelledAfterAcceptance,
    required this.lateCancellations,
  });

  final int completedInteractions;
  final int noShows;
  final int cancelledAfterAcceptance;
  final int lateCancellations;
}

/// Where the user studies and lives; names are in the request language.
class ProfileDetails {
  const ProfileDetails({
    required this.city,
    required this.faculty,
    this.dormitory,
    this.course,
    this.dormitoryAffiliation,
    this.facultyAffiliation,
  });

  final String city;
  final String faculty;
  final AffiliationState? dormitoryAffiliation;
  final AffiliationState? facultyAffiliation;

  /// Null when the user does not live in a dormitory.
  final String? dormitory;

  /// Null for employees.
  final int? course;
}

/// Another user's profile as the server shows it to the signed-in reader.
///
/// The server decides what the reader may see: a limited profile (graduate
/// or former employee) carries only the name, the type label and the rating,
/// and hidden details are absent with [detailsHidden] set.
class PublicProfile {
  const PublicProfile({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.accountKind,
    required this.limited,
    required this.ratingCount,
    this.rating,
    this.photoUrl,
    this.canSkills = const [],
    this.wantsSkills = const [],
    this.counters,
    this.tags = const [],
    this.details,
    this.detailsHidden = false,
    this.badges = const [],
    this.badgeProgress = const [],
  });

  /// Maps the server response.
  factory PublicProfile.fromOutput(PublicProfileOutput output) {
    final reputation = output.reputation;
    final completed = reputation.completedInteractions;
    final noShows = reputation.noShows;
    final cancelled = reputation.cancelledAfterAcceptance;
    final late = reputation.lateCancellations;
    final photo = output.photo;
    final skills = output.skills;
    final details = output.details;
    return PublicProfile(
      id: output.id,
      firstName: output.firstName,
      lastName: output.lastName,
      accountKind: accountKindOf(output.accountType.toJson()),
      limited: output.limited,
      rating: reputation.ratingState == ProfileReputationOutputRatingState.rated
          ? reputation.rating?.toDouble()
          : null,
      ratingCount: reputation.ratingCount,
      photoUrl: photo is ProfilePhoto ? photo.previewUrl : null,
      canSkills: skills is SkillsOutput
          ? [for (final tag in skills.can) tag.name]
          : const [],
      wantsSkills: skills is SkillsOutput
          ? [for (final tag in skills.wants) tag.name]
          : const [],
      counters:
          completed == null ||
              noShows == null ||
              cancelled == null ||
              late == null
          ? null
          : ProfileCounters(
              completedInteractions: completed,
              noShows: noShows,
              cancelledAfterAcceptance: cancelled,
              lateCancellations: late,
            ),
      tags: [
        for (final tag in reputation.tags ?? const <TagCountOutput>[])
          (code: tag.tag, count: tag.count),
      ],
      details: details is ProfileDetailsOutput
          ? ProfileDetails(
              city: details.city.name,
              faculty: details.faculty.name,
              dormitory: switch (details.dormitory) {
                final PlaceOutput place => place.name,
                _ => null,
              },
              course: details.course,
              dormitoryAffiliation: switch (output.dormitoryAffiliation) {
                PublicProfileOutputDormitoryAffiliationAffiliationState(
                  :final value,
                ) =>
                  value,
                _ => null,
              },
              facultyAffiliation: switch (output.facultyAffiliation) {
                PublicProfileOutputFacultyAffiliationAffiliationState(
                  :final value,
                ) =>
                  value,
                _ => null,
              },
            )
          : null,
      detailsHidden: output.detailsHidden,
      badges: output.badges ?? const [],
      badgeProgress: output.badgeProgress ?? const [],
    );
  }

  final List<BadgeOutput> badges;
  final List<BadgeProgressOutput> badgeProgress;

  final String id;
  final String firstName;
  final String lastName;
  final AccountKind accountKind;

  /// Graduates and former employees: only the name, label, rating and
  /// reviews.
  final bool limited;

  /// The smoothed rating; null while the profile has too few reviews.
  final double? rating;
  final int ratingCount;
  final String? photoUrl;
  final List<String> canSkills;
  final List<String> wantsSkills;
  final ProfileCounters? counters;

  /// Ready-made review tags and how many public reviews carry each.
  final List<({String code, int count})> tags;
  final ProfileDetails? details;

  /// The details exist but the owner's privacy settings hide them.
  final bool detailsHidden;

  String get name => '$firstName $lastName'.trim();
}
