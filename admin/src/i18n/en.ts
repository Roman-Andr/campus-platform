/** Application-specific UI strings (react-admin's own strings come from ra-language-*). */
export const en = {
  app: {
    title: 'Campus admin',
    login: {
      title: 'Sign in',
      email: 'Email address',
      emailCode: 'Email code',
      totpCode: 'Authenticator code',
      recoveryCode: 'Recovery code',
      emailHelp: 'Enter the sign-in code sent to %{email}.',
      sentAgain: 'A new code was sent.',
      useRecovery: 'Use a recovery code',
      useTotp: 'Use an authenticator code',
      setupHelp: 'Connect an authenticator app to protect your access to the panel.',
      scanHelp: 'Scan this QR code in your authenticator app, then enter the code it generates.',
      qr: 'Authenticator setup QR code',
      manualKey: 'Manual setup key:',
      recoveryHelp:
        'Save these one-time recovery codes in a secure place before opening the panel.',
      resend: 'Send a new email code',
      startOver: 'Start over',
      forbidden: 'Only moderators and administrators can sign in to this panel.',
      sessionEnded: 'Your panel session has ended. Sign in again.',
      failed: 'Sign-in failed. Try again.',
      retryAt: 'Try again at %{date} UTC.',
      action: {
        email: 'Send sign-in code',
        emailCode: 'Confirm email code',
        setup: 'Set up authenticator',
        confirm: 'Confirm authenticator',
        verify: 'Sign in',
        recovery: 'I saved the codes',
      },
    },
    dashboard: {
      title: 'Welcome',
      description: 'Campus administration panel. Sections will appear here as they are built.',
    },
    clientUpdate: {
      message: 'This panel version is no longer supported. Reload the panel to update.',
      reload: 'Reload panel',
      minimum: 'Minimum version: %{version}.',
    },
    officialLists: {
      title: 'Official affiliation lists',
      city: 'Campus city',
      kind: 'Area type',
      area: 'Area',
      format:
        'Use a UTF-8 CSV with the header email,area_id and one corporate address per row. Use the selected area ID in every row.',
      areaId: 'Selected area ID',
      file: 'CSV file',
      upload: 'Upload list',
      replaceTitle: 'Replace the official list?',
      replaceText:
        'A valid import replaces the previous list for this area. Existing confirmations remain in effect.',
      submit: 'Replace list',
      report: 'Import report',
      counts:
        'Matched: %{matched} · Confirmed: %{confirmed} · No account: %{not_found} · Invalid rows: %{error_count}',
      row: 'Row %{row}: %{error}',
      omitted: 'Additional row errors: %{count}',
      loadError: 'The request failed. Try again.',
      storageError: 'The CSV could not be stored. Check the file size and try again.',
      status: {
        pending: 'Waiting for the file',
        processing: 'Processing the CSV',
        completed: 'Import complete',
        rejected: 'Import rejected',
        superseded: 'A newer list for this area was imported',
        expired: 'Upload link expired',
      },
      failure: {
        invalid_csv: 'The file must be a UTF-8 CSV with the expected header and valid rows.',
        invalid_size: 'The CSV is empty or exceeds the maximum file size.',
        source_changed: 'The uploaded file changed or is no longer available. Upload it again.',
        processing_failed: 'The service could not process this upload. Try uploading again.',
      },
      rowErrors: {
        invalid_row: 'Expected two CSV fields',
        wrong_area: 'The area ID differs from the selected area',
        invalid_address: 'Invalid email address',
        non_corporate: 'The address is outside the university’s corporate domains',
        duplicate: 'Duplicate email address in this file',
        other_area: 'The address is already listed for another area of this type',
      },
    },
    affiliations: {
      title: 'User affiliations',
      userId: 'User ID',
      open: 'Open card',
      loadError: 'The request failed. Try again.',
      kind: { dormitory: 'Dormitory', faculty: 'Faculty' },
      state: {
        unspecified: 'Unspecified',
        claimed: 'Claimed',
        confirmed: 'Confirmed',
        expired: 'Expired',
        revoked: 'Revoked',
      },
      channel: {
        list: 'Official list',
        headman: 'In person with a headman',
        administrator: 'In person with an administrator',
      },
      expires: 'Expires %{date} (UTC)',
      confirm: 'Confirm affiliation',
      revoke: 'Revoke affiliation',
      document: 'Document checked in person',
      documents: { student_id: 'Student ID', pass: 'Campus pass' },
      reason: 'Reason for revocation',
    },
    apiStatus: {
      menu: 'API status',
      title: 'API status',
      checking: 'Checking…',
      ok: 'API is available',
      unavailable: 'API is unavailable: %{error}',
      retry: 'Check again',
    },
  },
};

type Strings<T> = { [K in keyof T]: T[K] extends string ? string : Strings<T[K]> };

/** Shape every locale must implement, so a missing key is a type error. */
export type AppMessages = Strings<typeof en>;
