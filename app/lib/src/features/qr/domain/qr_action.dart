/// The action a QR code confirms.
enum QrAction {
  /// The final confirmation of a meeting for a kind without stages.
  completion,

  /// The handover of a lent item: the owner shows, the borrower scans.
  loanHandover,

  /// The return of a lent item: the borrower shows, the owner scans.
  loanReturn,
}

/// Whether [action] is one of the loan stages.
bool qrActionIsLoan(QrAction action) =>
    action == QrAction.loanHandover || action == QrAction.loanReturn;
