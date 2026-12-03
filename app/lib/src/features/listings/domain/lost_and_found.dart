import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';

const lostAndFoundKind = 'lost_and_found';

String lostAndFoundDirectionLabel(
  AppLocalizations l,
  LostAndFoundDirection direction,
) => direction == LostAndFoundDirection.found
    ? l.lostFoundFound
    : l.lostFoundLost;

String documentTypeLabel(AppLocalizations l, LostAndFoundDocument type) =>
    switch (type) {
      LostAndFoundDocument.studentId => l.lostFoundStudentId,
      LostAndFoundDocument.pass => l.lostFoundPass,
      LostAndFoundDocument.passport => l.lostFoundPassport,
      _ => l.lostFoundOtherDocument,
    };

String listingDisplayTitle(AppLocalizations l, ListingOutput listing) =>
    lostAndFoundTitle(l, listing.title, listing.lostAndFoundDetails);

String lostAndFoundTitle(
  AppLocalizations l,
  String title,
  LostAndFoundOutput? notice,
) => switch (notice?.documentType) {
  final type? => documentTypeLabel(l, type),
  null => title,
};

String lostAndFoundResponseLabel(
  AppLocalizations l,
  LostAndFoundDirection direction,
) => direction == LostAndFoundDirection.found
    ? l.lostFoundClaim
    : l.lostFoundReport;

String lostAndFoundFailureMessage(AppLocalizations l, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.listingConflict),
      ) =>
        l.lostFoundConflict,
      ProblemFailure(
        :final problem,
        code: ProblemCodeKnown(
          value: ProblemCodeValue.lostAndFoundDateInvalid ||
              ProblemCodeValue.lostAndFoundPlaceInvalid ||
              ProblemCodeValue.lostAndFoundClaimInvalid ||
              ProblemCodeValue.lostAndFoundDocumentPhotosForbidden,
        ),
      ) =>
        problem.detail ?? l.listingEditorCheckField,
      ProblemFailure(status: 404) => l.listingUnavailable,
      _ => apiFailureMessage(l, error),
    };
