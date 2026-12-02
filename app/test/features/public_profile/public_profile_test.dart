import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/features/public_profile/domain/public_profile.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> reputation({bool limited = false}) => {
  'user_id': 'u1',
  'rating': limited ? 4.8 : null,
  'rating_state': limited ? 'rated' : 'few_reviews',
  'rating_count': limited ? 5 : 1,
  'completed_interactions': limited ? null : 3,
  'no_shows': limited ? null : 1,
  'cancelled_after_acceptance': limited ? null : 0,
  'late_cancellations': limited ? null : 2,
  'tags': limited
      ? null
      : [
          {'tag': 'friendly', 'count': 2},
        ],
};

void main() {
  test('a full response maps every visible field', () {
    final profile = PublicProfile.fromOutput(
      PublicProfileOutput.fromJson({
        'id': 'u1',
        'first_name': 'Анна',
        'last_name': 'Иванова',
        'account_type': 'former_employee',
        'limited': false,
        'photo': {
          'id': 'p1',
          'url': 'https://files.example/p1/photo',
          'preview_url': 'https://files.example/p1/preview',
          'expires_at': '2026-12-02T12:00:00Z',
        },
        'skills': {
          'can': [
            {'id': 't1', 'code': 'guitar', 'name': 'Guitar'},
          ],
          'wants': <Object?>[],
        },
        'reputation': reputation(),
        'details': {
          'city': {'id': 'c1', 'name': 'Moscow'},
          'faculty': {'id': 'f1', 'name': 'Law'},
          'dormitory': null,
          'course': null,
        },
        'details_hidden': false,
      }),
    );

    expect(profile.name, 'Анна Иванова');
    expect(profile.accountKind, AccountKind.formerEmployee);
    expect(profile.photoUrl, 'https://files.example/p1/preview');
    expect(profile.canSkills, ['Guitar']);
    expect(profile.rating, isNull);
    expect(profile.counters?.completedInteractions, 3);
    expect(profile.counters?.lateCancellations, 2);
    expect(profile.tags.single, (code: 'friendly', count: 2));
    expect(profile.details?.faculty, 'Law');
    expect(profile.details?.dormitory, isNull);
    expect(profile.detailsHidden, isFalse);
  });

  test('a limited response keeps only the rating', () {
    final profile = PublicProfile.fromOutput(
      PublicProfileOutput.fromJson({
        'id': 'u1',
        'first_name': 'Анна',
        'last_name': 'Иванова',
        'account_type': 'alumni',
        'limited': true,
        'photo': null,
        'skills': null,
        'reputation': reputation(limited: true),
        'details': null,
        'details_hidden': false,
      }),
    );

    expect(profile.accountKind, AccountKind.alumni);
    expect(profile.limited, isTrue);
    expect(profile.rating, 4.8);
    expect(profile.counters, isNull);
    expect(profile.tags, isEmpty);
    expect(profile.details, isNull);
    expect(profile.photoUrl, isNull);
  });

  test('policy values round-trip and unknown values fall back', () {
    expect(detailsPolicyOf('related'), DetailsPolicy.related);
    expect(detailsPolicyOf('students'), DetailsPolicy.students);
    expect(detailsPolicyOf('future'), DetailsPolicy.students);
    expect(
      detailsPolicyInput(DetailsPolicy.related),
      PrivacyInputDetailsPolicy.related,
    );
    expect(accountKindOf('employee'), AccountKind.employee);
    expect(accountKindOf('unknown'), AccountKind.student);
  });
}
