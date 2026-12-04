import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';

String complaintTargetLabel(AppLocalizations l, ComplaintTargetType target) =>
    switch (target) {
      ComplaintTargetTypeKnown(:final value) => switch (value) {
        ComplaintTargetTypeValue.listing => l.complaintTargetListing,
        ComplaintTargetTypeValue.message => l.complaintTargetMessage,
        ComplaintTargetTypeValue.review => l.complaintTargetReview,
        ComplaintTargetTypeValue.profile => l.complaintTargetProfile,
        ComplaintTargetTypeValue.comment => l.complaintTargetComment,
        ComplaintTargetTypeValue.publication => l.complaintTargetPublication,
      },
      ComplaintTargetTypeUnknown() => l.complaintTargetOther,
    };

String complaintStatusLabel(AppLocalizations l, ComplaintStatus status) =>
    switch (status) {
      ComplaintStatusKnown(:final value) => switch (value) {
        ComplaintStatusValue.open => l.complaintStatusOpen,
        ComplaintStatusValue.confirmed => l.complaintStatusConfirmed,
        ComplaintStatusValue.rejected => l.complaintStatusRejected,
      },
      ComplaintStatusUnknown() => l.complaintStatusUnknown,
    };

String complaintFailureMessage(AppLocalizations l, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(code: ProblemCode.complaintReasonInvalid) =>
        l.complaintReasonInvalid,
      ProblemFailure(code: ProblemCode.complaintOwnContent) =>
        l.complaintOwnContent,
      ProblemFailure(code: ProblemCode.complaintMessagesInvalid) =>
        l.complaintMessagesInvalid,
      ProblemFailure(code: ProblemCode.complaintCommentInvalid) =>
        l.complaintCommentInvalid,
      ProblemFailure(status: 403) => l.errorForbidden,
      ProblemFailure(status: 404) => l.errorNotFound,
      ProblemFailure(status: 409) => l.complaintConflict,
      ProblemFailure(status: 429) => l.errorRateLimited,
      _ => apiFailureMessage(l, error),
    };
