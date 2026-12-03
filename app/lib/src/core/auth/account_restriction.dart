import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/generated/campus_api.dart';

/// The server-confirmed restriction of the current session. Problem Details
/// can provide a reason and expiry before the decision ID is known.
class AccountRestriction {
  const AccountRestriction({
    required this.reason,
    this.decisionId,
    this.endsAt,
    this.cityTimezone,
  });

  factory AccountRestriction.fromJson(Map<String, dynamic> json) =>
      AccountRestriction(
        reason: json['reason'] as String,
        decisionId: json['decisionId'] as String?,
        endsAt: DateTime.tryParse(json['endsAt'] as String? ?? ''),
        cityTimezone: json['cityTimezone'] as String?,
      );

  final String reason;
  final String? decisionId;
  final DateTime? endsAt;
  final String? cityTimezone;

  Map<String, Object?> toJson() => {
    'reason': reason,
    'decisionId': decisionId,
    'endsAt': endsAt?.toIso8601String(),
    'cityTimezone': cityTimezone,
  };

  factory AccountRestriction.issued(AccountBlockInfo block, UserOutput user) =>
      AccountRestriction(
        reason: block.reason,
        decisionId: block.decisionId,
        endsAt: block.endsAt,
        cityTimezone: user.cityTimezone,
      );
}

final accountRestrictionProvider =
    NotifierProvider<AccountRestrictionState, AccountRestriction?>(
      AccountRestrictionState.new,
    );

/// A refresh response can confirm a block after the session was revoked.
/// Keep the notice in memory while the user decides whether to sign in again.
final revokedAccountRestrictionProvider =
    NotifierProvider<AccountRestrictionState, AccountRestriction?>(
      AccountRestrictionState.new,
    );

class AccountRestrictionState extends Notifier<AccountRestriction?> {
  @override
  AccountRestriction? build() => null;

  void update(AccountRestriction? restriction) => state = restriction;
}
