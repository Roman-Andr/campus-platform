import 'dart:convert';

import '../../../core/api/api_client.dart';
import '../../qr/domain/base64url.dart';
import '../../qr/domain/qr_document.dart';

extension ProfileAffiliations on UserOutput {
  String? areaId(AreaKind kind) => switch (kind) {
    AreaKind.dormitory => dormitoryId,
    AreaKind.faculty => facultyId,
    _ => null,
  };

  AffiliationState? affiliationState(AreaKind kind) => switch (kind) {
    AreaKind.dormitory => switch (dormitoryAffiliation) {
      UserOutputDormitoryAffiliationAffiliationState(:final value) => value,
      _ => null,
    },
    AreaKind.faculty => switch (facultyAffiliation) {
      UserOutputFacultyAffiliationAffiliationState(:final value) => value,
      _ => null,
    },
    _ => null,
  };

  String? confirmedAreaId(AreaKind kind) {
    if (accountType != UserOutputAccountType.student ||
        affiliationState(kind) != AffiliationState.confirmed) {
      return null;
    }
    return areaId(kind);
  }

  bool isHeadmanOf(AreaKind kind) {
    final area = confirmedAreaId(kind);
    return area != null &&
        roles.any(
          (assignment) =>
              assignment.role == Role.headman &&
              switch (kind) {
                AreaKind.dormitory => assignment.dormitoryId == area,
                AreaKind.faculty => assignment.facultyId == area,
                _ => false,
              },
        );
  }

  bool get canVerifyAffiliations =>
      isHeadmanOf(AreaKind.dormitory) || isHeadmanOf(AreaKind.faculty);

  bool canShowAffiliationCode(AreaKind kind) =>
      areaId(kind) != null &&
      switch (affiliationState(kind)) {
        AffiliationState.claimed || AffiliationState.expired => true,
        AffiliationState.confirmed => kind == AreaKind.dormitory,
        _ => false,
      };
}

AreaKind? affiliationKind(Visibility visibility) => switch (visibility) {
  VisibilityKnown(value: VisibilityValue.dormitory) => AreaKind.dormitory,
  VisibilityKnown(value: VisibilityValue.faculty) => AreaKind.faculty,
  _ => null,
};

Map<String, Object?> affiliationPayload(String payload) {
  final bytes = tryBase64UrlDecode(payload);
  if (bytes != null) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is Map<String, Object?> &&
        decoded['v'] == onlineQrVersion &&
        decoded['purpose'] == 'affiliation') {
      return decoded;
    }
  }
  throw const FormatException('Invalid affiliation QR payload');
}

AffiliationScanInput? scannedAffiliation(String raw) {
  final document = QrScanDocument.fromEncoded(raw);
  if (document == null) return null;
  try {
    affiliationPayload(document.payload);
    return AffiliationScanInput(
      payload: document.payload,
      signature: document.signature,
    );
  } on FormatException {
    return null;
  }
}
