import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';

const minutesPerHalfPoint = 30;
const _maxDurationMinutes = 2147483647;

int? parsePointsDuration(String text) {
  final minutes = int.tryParse(text.trim(), radix: 10);
  return minutes != null &&
          minutes > 0 &&
          minutes <= _maxDurationMinutes &&
          minutes % minutesPerHalfPoint == 0
      ? minutes
      : null;
}

String formatPoints(AppLocalizations l, num points, {bool signed = false}) {
  final formatted = NumberFormat.decimalPattern(l.localeName).format(points);
  return signed && points > 0 ? '+$formatted' : formatted;
}

String pointsOperationTitle(AppLocalizations l, PointsOperationOutput item) =>
    switch (item.kind) {
      OperationKind.start => l.pointsEntryStart,
      OperationKind.reserve => l.pointsEntryReserve,
      OperationKind.release => l.pointsEntryRelease,
      OperationKind.transfer =>
        item.balanceDelta > 0 ? l.pointsEntryReceived : l.pointsEntrySent,
      OperationKind.delete => l.pointsEntryDelete,
      OperationKind.compensation => l.pointsEntryCompensation,
      _ => l.pointsEntryOther,
    };

bool listingAuthorPaysPoints(ListingOutput listing) =>
    switch (listing.direction) {
      ListingOutputDirectionSkillDirection(value: SkillDirection.teach) =>
        false,
      _ => true,
    };
