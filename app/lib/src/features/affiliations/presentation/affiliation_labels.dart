import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../application/affiliations.dart';

String affiliationAreaLabel(AppLocalizations l, AreaKind kind) =>
    switch (kind) {
      AreaKind.dormitory => l.profileDormitory,
      AreaKind.faculty => l.profileFaculty,
      _ => l.listingScope,
    };

String affiliationStatusLabel(AppLocalizations l, AffiliationState? state) =>
    switch (state) {
      AffiliationState.confirmed => l.affiliationConfirmed,
      AffiliationState.expired => l.affiliationExpired,
      AffiliationState.revoked => l.affiliationRevoked,
      _ => l.affiliationUnconfirmed,
    };

String affiliationFailureMessage(AppLocalizations l, Object error) {
  if (error is ExpiredAffiliationCode) return l.affiliationCodeExpired;
  if (ApiFailure.from(error) case ProblemFailure(:final code)) {
    return switch (code) {
      ProblemCode.forbidden => l.affiliationWrongArea,
      ProblemCode.affiliationRequired => l.affiliationFeedLocked,
      ProblemCode.affiliationChanged => l.affiliationClaimChanged,
      ProblemCode.affiliationStateConflict => l.affiliationStateChanged,
      ProblemCode.qrExpired => l.affiliationCodeExpired,
      ProblemCode.qrNonceReused => l.affiliationCodeUsed,
      ProblemCode.qrPayloadInvalid ||
      ProblemCode.qrSignatureInvalid ||
      ProblemCode.qrKeyInvalid ||
      ProblemCode.qrIssuedInFuture => l.affiliationInvalidCode,
      _ => apiFailureMessage(l, error),
    };
  }
  return apiFailureMessage(l, error);
}
