import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/features/affiliations/domain/affiliation.dart';
import 'package:campus/src/features/listings/domain/publication.dart';
import 'package:campus/src/features/listings/presentation/components/listing_editor_binding.dart';
import 'package:campus/src/features/qr/domain/base64url.dart';
import 'package:campus/src/features/qr/domain/qr_document.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

UserOutput userFor(
  String? dormitory,
  String? faculty, {
  String account = 'student',
  String scope = 'dorm-dubki',
}) => UserOutput.fromJson({
  ...userJson,
  ...filledProfileJson,
  'account_type': account,
  'dormitory_affiliation': dormitory,
  'faculty_affiliation': faculty,
  'roles': [
    {'role': 'headman', 'dormitory_id': scope, 'faculty_id': null},
  ],
});

void main() {
  test('only current confirmed areas are available for publication', () {
    for (final state in [null, 'claimed', 'expired', 'revoked', 'confirmed']) {
      final user = userFor(state, 'confirmed');
      final confirmed = state == 'confirmed';
      expect(
        user.confirmedAreaId(AreaKind.dormitory),
        confirmed ? 'dorm-dubki' : null,
      );
      expect(user.canVerifyAffiliations, confirmed);
      expect(listingEditorScopes(user), [
        Visibility.city,
        Visibility.faculty,
        if (confirmed) Visibility.dormitory,
      ]);
    }
    expect(
      listingEditorScopes(
        userFor('confirmed', 'confirmed', account: 'employee'),
      ),
      [Visibility.city],
    );
    expect(
      publicationScopes(userFor('confirmed', 'confirmed', scope: 'other')),
      isEmpty,
    );
  });

  test(
    'claimed and expired areas get a code, with a dormitory renewal path',
    () {
      expect(
        userFor('claimed', 'expired').canShowAffiliationCode(AreaKind.faculty),
        isTrue,
      );
      expect(
        userFor(
          'claimed',
          'expired',
        ).canShowAffiliationCode(AreaKind.dormitory),
        isTrue,
      );
      expect(
        userFor(
          'confirmed',
          'confirmed',
        ).canShowAffiliationCode(AreaKind.dormitory),
        isTrue,
      );
      expect(
        userFor(
          'confirmed',
          'confirmed',
        ).canShowAffiliationCode(AreaKind.faculty),
        isFalse,
      );
      expect(
        userFor(
          'revoked',
          'revoked',
        ).canShowAffiliationCode(AreaKind.dormitory),
        isFalse,
      );
    },
  );

  test('scan distinguishes affiliation QR and preserves the envelope', () {
    String encode(Map<String, Object?> claims) => QrScanDocument(
      payload: base64UrlNoPadding(utf8.encode(jsonEncode(claims))),
      signature: base64UrlNoPadding(List.filled(64, 0)),
    ).encode();

    final affiliation = encode({'v': 1, 'purpose': 'affiliation'});
    expect(scannedAffiliation(affiliation)!.toJson(), jsonDecode(affiliation));
    expect(
      scannedAffiliation(encode({'v': 2, 'purpose': 'affiliation'})),
      isNull,
    );
    expect(
      scannedAffiliation(encode({'v': 1, 'interaction_id': 'meeting'})),
      isNull,
    );
    expect(scannedAffiliation('invalid'), isNull);
  });
}
