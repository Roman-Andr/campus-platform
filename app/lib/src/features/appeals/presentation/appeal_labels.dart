import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../complaints/application/complaints.dart';
import '../../complaints/presentation/complaint_labels.dart';
import '../../disputes/presentation/dispute_labels.dart';
import '../../profile/application/my_profile.dart';

String appealTargetLabel(AppLocalizations l, AppealTarget target) =>
    switch (target) {
      AppealTarget.accountBlock => l.accountBlockTitle,
      AppealTarget.contentHide => l.appealContentHide,
      AppealTarget.disputeResolution => l.disputeDecisionTitle,
      AppealTarget.affiliationRevocation => l.appealAffiliationRevocation,
      _ => l.appealOriginalDecision,
    };

String appealSourceTitle(AppLocalizations l, AppealSourceOutput source) {
  if (source.target == AppealTarget.contentHide) {
    return l.appealHiddenTarget(
      complaintTargetLabel(l, ComplaintTargetType.fromJson(source.objectType)),
    );
  }
  return appealTargetLabel(l, source.target);
}

String appealSourceReason(
  BuildContext context,
  WidgetRef ref,
  AppealSourceOutput source,
) {
  final l = context.l10n;
  final codes = source.reasonCodes ?? const [];
  if (codes.isNotEmpty) {
    final language = Localizations.localeOf(context).languageCode;
    final catalog = ref.watch(complaintReasonsProvider(language)).value ?? [];
    final names = {for (final reason in catalog) reason.code: reason.name};
    final reasons = [
      for (final code in codes) names[code] ?? l.appealReasonUnavailable,
    ];
    return reasons.toSet().join('\n');
  }
  if (source.reason case final reason? when reason.trim().isNotEmpty) {
    return reason;
  }
  if (source.disputeAction case final action?) {
    return disputeActionLabel(l, action.toJson() as String?);
  }
  return l.appealReasonUnavailable;
}

String appealFailureMessage(AppLocalizations l, Object error) {
  final failure = ApiFailure.from(error);
  return switch (failure) {
    ProblemFailure(code: ProblemCode.appealExists) => l.appealAlreadyFiled,
    ProblemFailure(code: ProblemCode.idempotencyKeyReused) =>
      l.disputeRequestChanged,
    ProblemFailure(status: 403 || 404) => l.appealUnavailable,
    _ => apiFailureMessage(l, failure),
  };
}

String Function(DateTime) appealCityTime(BuildContext context, WidgetRef ref) {
  final l = context.l10n;
  final restriction = ref.watch(accountRestrictionProvider);
  final profile = ref.watch(myProfileProvider).value;
  var zone =
      restriction?.cityTimezone ??
      profile?.cityTimezone ??
      ref.read(authStorageProvider).current?.cityTimezone ??
      'UTC';
  try {
    cityLocation(zone);
  } on tz.LocationNotFoundException {
    zone = 'UTC';
  }
  return (instant) => formatCityTime(
    instant,
    timezone: zone,
    city: zone,
    l10n: l,
    includeDate: true,
    alwaysShowZone: true,
  );
}
