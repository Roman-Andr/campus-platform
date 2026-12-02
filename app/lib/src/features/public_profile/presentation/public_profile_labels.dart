import 'package:intl/intl.dart';

import '../../../core/l10n/l10n.dart';
import '../domain/public_profile.dart';

/// The localized type label of [kind].
String accountKindLabel(AppLocalizations l10n, AccountKind kind) =>
    switch (kind) {
      AccountKind.student => l10n.profileAccountStudent,
      AccountKind.employee => l10n.profileAccountEmployee,
      AccountKind.alumni => l10n.profileAccountAlumni,
      AccountKind.formerEmployee => l10n.profileAccountFormerEmployee,
    };

/// The rating with one decimal in the interface language.
String ratingText(AppLocalizations l10n, double rating) =>
    NumberFormat('0.0', l10n.localeName).format(rating);

/// The short name of [policy] in the radio list and on the own profile.
String detailsPolicyLabel(AppLocalizations l10n, DetailsPolicy policy) =>
    switch (policy) {
      DetailsPolicy.students => l10n.detailsPolicyStudents,
      DetailsPolicy.related => l10n.detailsPolicyRelated,
    };

/// The explanation of [policy] under its radio option.
String detailsPolicyHint(AppLocalizations l10n, DetailsPolicy policy) =>
    switch (policy) {
      DetailsPolicy.students => l10n.detailsPolicyStudentsHint,
      DetailsPolicy.related => l10n.detailsPolicyRelatedHint,
    };
