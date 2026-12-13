// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Campus';

  @override
  String get homeWelcome => 'Welcome to Campus';

  @override
  String get homePlaceholder =>
      'Listings, events and group purchases of your community will appear here.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsLanguageSystem => 'System default';

  @override
  String get settingsLanguageRussian => 'Русский';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsTheme => 'Theme';

  @override
  String get settingsThemeSystem => 'System default';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeDark => 'Dark';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String settingsAppearanceSummary(String palette, String mode) {
    return '$palette · $mode';
  }

  @override
  String get settingsNotificationInbox => 'Notification inbox';

  @override
  String get settingsPrivacy => 'Privacy';

  @override
  String get settingsSaveError =>
      'Couldn\'t save your preference on this device.';

  @override
  String get settingsLoadError =>
      'Couldn\'t load preferences from this device.';

  @override
  String get errorNetwork =>
      'Can\'t reach the server. Check your internet connection and try again.';

  @override
  String get errorServer =>
      'Something went wrong on the server. Please try again later.';

  @override
  String get errorRequest => 'Couldn\'t complete the action. Please try again.';

  @override
  String get errorNotFound => 'Not found: it may have been deleted.';

  @override
  String get errorForbidden => 'You don\'t have access to this action.';

  @override
  String get errorValidation => 'Please check the information you entered.';

  @override
  String get errorListChanged => 'The list has changed. Please refresh it.';

  @override
  String get errorUpdateRequired =>
      'This version of the app is out of date. Please update the app.';

  @override
  String get errorUnexpected => 'Something went wrong. Please try again.';

  @override
  String get errorRetry => 'Try again';

  @override
  String get offlineActionsHint =>
      'Connect to book, cancel, pay, or use the assistant.';

  @override
  String offlineSavedAt(String time) {
    return 'Offline · Data saved $time';
  }

  @override
  String get localListingDrafts => 'Drafts on this device';

  @override
  String get offlineBanner => 'You\'re offline';

  @override
  String get updateTitle => 'Update required';

  @override
  String get updateBody =>
      'This version of the app is no longer supported. Install the new version to continue.';

  @override
  String updateBodyVersion(String version) {
    return 'This version of the app is no longer supported. Install version $version or newer to continue.';
  }

  @override
  String get updateDownload => 'Download update';

  @override
  String get updateDownloadFailed => 'Couldn\'t open the download page.';

  @override
  String get updateRecheck => 'Check again';

  @override
  String get updateChecking => 'Checking version…';

  @override
  String get updateCheckUnsupported =>
      'The server still requires a newer app version.';

  @override
  String get updateCheckFailed => 'Couldn\'t verify this version. Try again.';

  @override
  String get errorRateLimited =>
      'Too many requests. Wait a little and try again.';

  @override
  String get signInAccessTitle => 'Only for our university';

  @override
  String get signInEmailIntro =>
      'University e-mail or a linked backup address.';

  @override
  String get signInEmailLabel => 'E-mail address';

  @override
  String get signInEmailHint => 'name@edu.ru';

  @override
  String get signInEmailHelp =>
      'Use an address you can access. We’ll send your sign-in code there.';

  @override
  String get signInEmailInvalid =>
      'Enter an e-mail address, e.g. ivanov@edu.hse.ru.';

  @override
  String get signInGetCode => 'Get code';

  @override
  String get signInCodeTitle => 'Code from the e-mail';

  @override
  String signInCodeSent(String email) {
    return 'We sent a code to $email. If there is no e-mail, check the spam folder.';
  }

  @override
  String get signInCodeLabel => '6-digit code';

  @override
  String get signInCodeIncomplete => 'Enter all 6 digits of the code.';

  @override
  String get signInSubmit => 'Sign in';

  @override
  String get signInResend => 'Send the code again';

  @override
  String signInResendIn(String wait) {
    return 'You can send the code again in $wait';
  }

  @override
  String get signInResent => 'A new code has been sent';

  @override
  String get signInChangeEmail => 'Change e-mail';

  @override
  String get signInNameTitle => 'Sign up';

  @override
  String get signInNameIntro =>
      'This is your first sign-in. Enter your first and last names: other students will see them.';

  @override
  String get signInFirstName => 'First name';

  @override
  String get signInLastName => 'Last name';

  @override
  String get signInNameRequired => 'Fill in this field.';

  @override
  String get signInNameInvalid =>
      'Use only letters, spaces, hyphens and apostrophes.';

  @override
  String get signInFinish => 'Sign up';

  @override
  String get authErrorDomain =>
      'This address is not a university e-mail. Sign in with an address in the university domain.';

  @override
  String get authErrorCodeInvalid =>
      'Wrong code. Check the e-mail and try again.';

  @override
  String get authErrorCodeExpired =>
      'The code has expired or was already used. Request a new code.';

  @override
  String get authErrorAttemptsExceeded =>
      'Too many wrong attempts. Request a new code.';

  @override
  String authErrorRateLimitedFor(String wait) {
    return 'Too many attempts. Try again in $wait.';
  }

  @override
  String waitSeconds(int count) {
    return '$count s';
  }

  @override
  String waitMinutes(int count) {
    return '$count min';
  }

  @override
  String get accountDeletionTitle => 'Delete account';

  @override
  String get accountDeletionBody =>
      'Your profile, photos and listings will be removed after a grace period. Your messages and reviews will stay visible under “Deleted user”. You can cancel while deletion is pending.';

  @override
  String get accountDeletionConfirmBody =>
      'Schedule deletion of your account? Until you cancel, you cannot publish listings or respond to them.';

  @override
  String get accountDeletionKeep => 'Keep account';

  @override
  String get accountDeletionConfirm => 'Schedule deletion';

  @override
  String accountDeletionScheduled(String date, String time) {
    return 'Account deletion is scheduled for $date, $time.';
  }

  @override
  String accountDeletionDeferred(String date, String time) {
    return 'Deletion scheduled for $date, $time is postponed until your obligations are resolved.';
  }

  @override
  String get accountDeletionCancel => 'Cancel deletion';

  @override
  String get accountDeletionObligations =>
      'Resolve these obligations before deleting your account';

  @override
  String accountDeletionLoan(String title) {
    return 'Item to return · $title';
  }

  @override
  String accountDeletionPurchase(String title) {
    return 'Paid order awaiting pickup · $title';
  }

  @override
  String accountDeletionDispute(String title) {
    return 'Open dispute · $title';
  }

  @override
  String get accountDeletionPendingError =>
      'Cancel account deletion to publish or respond again.';

  @override
  String get settingsAccount => 'Account';

  @override
  String get signOut => 'Sign out';

  @override
  String get profileTitle => 'Profile';

  @override
  String get profileSetupTitle => 'Your profile';

  @override
  String get profileSetupIntro =>
      'Tell us where you study and live: you will see listings of your dormitory, faculty and city.';

  @override
  String get profileEditTitle => 'Edit profile';

  @override
  String get profileCity => 'Campus city';

  @override
  String get profileDormitory => 'Dormitory';

  @override
  String get profileNoDormitory => 'I don\'t live in a dormitory';

  @override
  String get profileFaculty => 'Faculty';

  @override
  String get profileCourse => 'Year of study';

  @override
  String get profileChoose => 'Choose from the list.';

  @override
  String get profilePlaceUnavailable =>
      'This option is no longer available, choose another one.';

  @override
  String get profileContinue => 'Continue';

  @override
  String get profileSave => 'Save';

  @override
  String get profileEmail => 'E-mail';

  @override
  String get profileAccountStudent => 'Student';

  @override
  String get profileAccountEmployee => 'Employee';

  @override
  String get profileAccountAlumni => 'Graduate';

  @override
  String get profileAccountFormerEmployee => 'Former employee';

  @override
  String profileCourseValue(int course) {
    return 'Year $course';
  }

  @override
  String get profileEmails => 'E-mail addresses';

  @override
  String get emailsBackupHint =>
      'The backup address is only for signing in and security notifications. It gives no rights and does not change the account type.';

  @override
  String get emailsKindCorporate => 'Corporate';

  @override
  String get emailsKindBackup => 'Backup';

  @override
  String get emailsAddCorporate => 'Add corporate address';

  @override
  String get emailsAddBackup => 'Add backup address';

  @override
  String get emailsReplaceBackup => 'Replace backup address';

  @override
  String get emailsEmailLabel => 'E-mail address';

  @override
  String get emailsGetCode => 'Get code';

  @override
  String emailsCodeSent(String email) {
    return 'We sent a code to $email.';
  }

  @override
  String get emailsConfirm => 'Confirm';

  @override
  String get emailsDelete => 'Delete';

  @override
  String get emailsCancel => 'Cancel';

  @override
  String emailsDeleteConfirm(String email) {
    return 'Delete the address $email?';
  }

  @override
  String get emailsDeleted => 'Address deleted';

  @override
  String get emailsSaved => 'Address added';

  @override
  String get emailsLastCorporateNote =>
      'The only corporate address cannot be deleted.';

  @override
  String get emailsEmpty => 'No linked addresses';

  @override
  String get emailsEmptyHint =>
      'Add an address and confirm it with the code we send you.';

  @override
  String get emailsVerified => 'Verified';

  @override
  String get emailsErrorTaken =>
      'This address is already in use. Use another one.';

  @override
  String get emailsErrorCorporateDomain =>
      'Use an address in a university domain.';

  @override
  String get emailsErrorBackupDomain =>
      'A backup address must not be in a university domain.';

  @override
  String emailsErrorRateLimitedFor(String wait) {
    return 'Too many requests. Try again in $wait.';
  }

  @override
  String get listingsCity => 'City';

  @override
  String get listingsEmpty => 'Nothing here yet';

  @override
  String get listingsMore => 'Load more';

  @override
  String get listingsFirst => 'First page';

  @override
  String get itemDetailTitle => 'Item';

  @override
  String get itemAskAuthor => 'Ask a question';

  @override
  String get itemMyArrangement => 'My arrangement';

  @override
  String get itemProposeExchange => 'Propose an exchange';

  @override
  String get itemAuthorUnavailable => 'Author unavailable';

  @override
  String get itemScopeUniversity => 'University';

  @override
  String get itemOpenPhoto => 'Open photo';

  @override
  String get listingDetails => 'Listing';

  @override
  String listingAuthor(String name) {
    return 'Author: $name';
  }

  @override
  String get listingReserve => 'Reserve';

  @override
  String get listingCreate => 'Give away an item';

  @override
  String get listingTitle => 'Title';

  @override
  String get listingDescription => 'Description';

  @override
  String get listingScope => 'Visibility area';

  @override
  String get listingAudience => 'Audience';

  @override
  String get listingStudents => 'Students';

  @override
  String get listingCommunity => 'Community';

  @override
  String get listingPublish => 'Publish';

  @override
  String get listingsMine => 'My listings and participation';

  @override
  String get listingsOwn => 'My listings';

  @override
  String get listingsReservations => 'My participation';

  @override
  String get listingIncoming => 'Incoming requests';

  @override
  String get feedPinned => 'Pinned';

  @override
  String feedPinnedUntil(String date) {
    return 'Pinned until $date';
  }

  @override
  String get feedFilterAllKinds => 'All types';

  @override
  String get feedFilterAllCategories => 'All categories';

  @override
  String get feedFilterAllDormitories => 'All dormitories';

  @override
  String get feedFiltersReset => 'Reset filters';

  @override
  String get feedCreatePublication => 'Post a notice';

  @override
  String get feedEditPublication => 'Edit notice';

  @override
  String get feedPublicationScope => 'Publish in';

  @override
  String get feedPinUntil => 'Pinned until';

  @override
  String get feedPinInFuture => 'Choose a future date and time.';

  @override
  String get feedNoScope => 'You have no area to publish in.';

  @override
  String get feedUnpin => 'Unpin';

  @override
  String get listingKindPublication => 'Notice';

  @override
  String get reservationPending => 'Pending';

  @override
  String get reservationAccepted => 'Accepted';

  @override
  String get reservationRejected => 'Rejected';

  @override
  String get reservationCancelled => 'Cancelled';

  @override
  String get reservationAccept => 'Accept';

  @override
  String get reservationReject => 'Reject';

  @override
  String get listingActive => 'Available';

  @override
  String get listingBusy => 'Reserved';

  @override
  String get listingExpired => 'Expired';

  @override
  String get listingConflict =>
      'This item is already reserved or no longer available. Refresh the listing.';

  @override
  String get listingForbidden => 'This action is unavailable for your account.';

  @override
  String get listingCategory => 'Category';

  @override
  String get listingCategoriesEmpty =>
      'Categories are unavailable. Please try again later.';

  @override
  String get listingDraft => 'Draft';

  @override
  String get listingCompleted => 'Completed';

  @override
  String get listingHidden => 'Hidden';

  @override
  String get reservationNoShow => 'No show';

  @override
  String get listingStatusUnknown => 'Status unavailable';

  @override
  String cityTimeZone(String time, String city, String offset) {
    return '$time, $city, $offset';
  }

  @override
  String cityDateTimeHelp(String city) {
    return 'Date and time: $city';
  }

  @override
  String get chooseCityDateTime => 'Choose date and time';

  @override
  String get cityTimeDoesNotExist =>
      'This time does not exist in the city time zone. Choose another time.';

  @override
  String get consentDocuments => 'Consents and documents';

  @override
  String get consentOptionalTitle => 'Optional consent';

  @override
  String get consentDocumentsEmpty => 'No documents available';

  @override
  String get consentDocumentsEmptyHint =>
      'Try loading the current versions again.';

  @override
  String get consentRules => 'Community rules';

  @override
  String get consentPrivacy => 'Privacy policy';

  @override
  String get consentProcessing => 'Personal data processing consent';

  @override
  String get consentCrossBorder => 'Cross-border data transfer';

  @override
  String get consentAcceptRequired =>
      'I accept the community rules, privacy policy and personal data processing consent (required).';

  @override
  String get consentCrossBorderOptional =>
      'I consent to cross-border data transfer (optional).';

  @override
  String get consentCrossBorderEffects =>
      'Enables full push notification text, the Telegram bot and AI features.';

  @override
  String get consentUpdateTitle => 'Updated documents';

  @override
  String get consentUpdateIntro =>
      'Read and accept the current document versions to continue.';

  @override
  String get consentContinue => 'Accept and continue';

  @override
  String get consentClose => 'Close';

  @override
  String get consentCancel => 'Cancel';

  @override
  String get consentRevoke => 'Revoke consent';

  @override
  String get consentRevokeTitle => 'Revoke data transfer consent?';

  @override
  String get consentRevokeEffects =>
      'Push notifications will contain no names or message text. The Telegram bot and AI features will be disabled.';

  @override
  String get devicesTitle => 'Devices';

  @override
  String get devicesCurrent => 'This device';

  @override
  String get devicesUnknown => 'Unnamed device';

  @override
  String get devicesSignOutAll => 'Sign out of all devices';

  @override
  String get devicesConfirmAll =>
      'Sign out of all devices, including this one?';

  @override
  String get devicesEndOthers => 'End other sessions';

  @override
  String get devicesConfirmOthers =>
      'You will be signed out on your other devices. You will stay signed in on this device.';

  @override
  String devicesConfirmOne(String device) {
    return 'Sign out of $device?';
  }

  @override
  String get devicesCancel => 'Cancel';

  @override
  String devicesSignedIn(String time) {
    return 'Signed in: $time';
  }

  @override
  String devicesLastActive(String time) {
    return 'Last active: $time';
  }

  @override
  String get devicesEmpty => 'No active sessions';

  @override
  String get devicesConfirmCurrent => 'Sign out of this device?';

  @override
  String get devicesCurrentEffect => 'You will return to the sign-in screen.';

  @override
  String get devicesOtherEffect => 'You will stay signed in on this device.';

  @override
  String get devicesEmptyHint => 'Pull to refresh the list of sessions.';

  @override
  String devicesPlatform(String platform) {
    String _temp0 = intl.Intl.selectLogic(platform, {
      'android': 'Android',
      'web': 'Web browser',
      'desktop': 'Desktop',
      'telegram': 'Telegram',
      'admin': 'Admin panel',
      'other': 'Other platform',
    });
    return '$_temp0';
  }

  @override
  String photoCount(int count, int limit) {
    return 'Photos: $count of $limit';
  }

  @override
  String get photoChoose => 'Choose photos';

  @override
  String get photoTake => 'Take a photo';

  @override
  String photoUploading(int percent) {
    return 'Uploading: $percent%';
  }

  @override
  String get photoProcessing => 'Processing…';

  @override
  String photoRejected(String reason) {
    return 'Rejected: $reason';
  }

  @override
  String photoRejectedTooLarge(int megabytes) {
    return 'the file is larger than $megabytes MB';
  }

  @override
  String get photoRejectedUnsupported =>
      'unsupported format, use JPEG, PNG, WebP or HEIC';

  @override
  String get photoRejectedTooManyPixels => 'the resolution is too high';

  @override
  String get photoRejectedInvalidImage => 'the file is damaged or not an image';

  @override
  String get photoRejectedOther => 'the photo can\'t be used';

  @override
  String get photoRemove => 'Remove photo';

  @override
  String get photoMoveEarlier => 'Move earlier';

  @override
  String photoLimit(int limit) {
    return 'You can add up to $limit photos';
  }

  @override
  String photoTooLarge(String name, int megabytes) {
    return '$name: the file is larger than $megabytes MB';
  }

  @override
  String get photoWait => 'Wait until the photos finish uploading';

  @override
  String photoOf(int index, int count) {
    return 'Photo $index of $count';
  }

  @override
  String get photoPreview => 'Photo preview';

  @override
  String get listingSaveDraft => 'Save draft';

  @override
  String get listingSaveChanges => 'Save changes';

  @override
  String get listingEditDraft => 'Edit draft';

  @override
  String get itemEditorNew => 'New item';

  @override
  String get itemEditorFormat => 'Format';

  @override
  String get itemEditorGiveaway => 'Give away';

  @override
  String get itemEditorExchange => 'Exchange';

  @override
  String get itemEditorLoan => 'Lend';

  @override
  String get itemEditorDetails => 'About the item';

  @override
  String get itemEditorEdit => 'Edit listing';

  @override
  String get itemExchangeTerms => 'What you want in return';

  @override
  String get itemExchangeTermsOptional => 'Optional';

  @override
  String get itemExchangeTermsTooLong => 'Shorten what you want in return.';

  @override
  String get itemEditorLoanTerms => 'Return terms';

  @override
  String get itemEditorArea => 'Area';

  @override
  String get itemEditorUnavailableScope =>
      'This area is unavailable. Choose another one.';

  @override
  String get itemEditorVisibilityFixed =>
      'Area and audience are set when you create the listing.';

  @override
  String get itemEditorEmployeeAudience =>
      'Staff listings are visible to the whole community.';

  @override
  String get itemEditorPhotos => 'Photos';

  @override
  String get itemEditorLoadingPhotos => 'Loading attached photos…';

  @override
  String get itemEditorCover => 'Cover photo';

  @override
  String get itemEditorPhotoReady => 'Photo ready';

  @override
  String get itemEditorPhotoLater => 'Move photo later';

  @override
  String get itemEditorLoadingCategories => 'Loading categories…';

  @override
  String get itemDraftDiscard => 'Discard local draft';

  @override
  String get itemDraftDiscardBody =>
      'Remove this draft and its photos from this device?';

  @override
  String get itemDraftSaveLocal => 'Save on this device';

  @override
  String get itemDraftOnDevice =>
      'Draft stored on this device. You can reopen it from the same item format in Create.';

  @override
  String get itemDraftOffline =>
      'You can save on this device. Saving to Campus, uploading photos and publishing require a connection.';

  @override
  String get itemDraftLocalPhoto => 'On this device';

  @override
  String get itemDraftReadFailed =>
      'Could not open the draft stored on this device.';

  @override
  String get itemDraftWriteFailed => 'Could not save the draft on this device.';

  @override
  String get itemDraftRetryServer => 'Retry saving to Campus';

  @override
  String get itemDraftRetryPending =>
      'Campus has not confirmed the last save. Retry to check the result and finish saving.';

  @override
  String get itemDraftRetryExpired =>
      'The last save could not be confirmed in time. Check My listings for the item.';

  @override
  String get itemEditorOffline =>
      'You can keep editing offline. Connect to save or publish.';

  @override
  String get itemEditorPreview => 'Preview';

  @override
  String get itemEditorPreviewNotice =>
      'Review your listing before publishing.';

  @override
  String get itemEditorUnsavedTitle => 'Save your changes?';

  @override
  String get itemEditorUnsavedBody =>
      'Save your changes to return to them later. Leaving without saving discards your edits.';

  @override
  String get itemEditorKeepEditing => 'Keep editing';

  @override
  String get itemEditorDiscard => 'Leave without saving';

  @override
  String get itemEditorPhotosUnsaved =>
      'The listing was saved. Photos still need to be attached.';

  @override
  String get itemEditorSavePhotos => 'Save photos';

  @override
  String get listingRepublish => 'Publish again';

  @override
  String get listingExtend => 'Extend listing';

  @override
  String get listingsArchive => 'Archive';

  @override
  String get reservationCancel => 'Cancel request or reservation';

  @override
  String get reservationRejectedExpired => 'The listing expired.';

  @override
  String get reservationRejectedClosed => 'The author closed the listing.';

  @override
  String get reservationRejectedTimeout =>
      'The author did not respond in time.';

  @override
  String get reservationRejectedAuthor => 'The author rejected the request.';

  @override
  String get reservationRejectedOther => 'The request was rejected.';

  @override
  String listingHiddenReason(String reason) {
    return 'Hidden: $reason';
  }

  @override
  String listingRateLimitedFor(int seconds) {
    return 'Too many requests. Try again in $seconds seconds.';
  }

  @override
  String get listingVersionConflict =>
      'The listing changed. Reopen it before editing.';

  @override
  String get listingShare => 'Share';

  @override
  String get listingShareTelegram => 'Share Telegram link';

  @override
  String get listingLinkCopied => 'Link copied';

  @override
  String get listingShareFailed => 'Could not share the link';

  @override
  String get listingPoster => 'Poster QR code';

  @override
  String get listingPosterClose => 'Close';

  @override
  String get listingPosterSavePng => 'Save PNG';

  @override
  String get listingPosterSavePdf => 'Save printable PDF';

  @override
  String get listingPosterSharePng => 'Share PNG';

  @override
  String get listingPosterSharePdf => 'Share PDF';

  @override
  String get listingPosterExportFailed => 'Could not export the poster';

  @override
  String get listingUnavailable =>
      'The listing is unavailable. It may have been removed or access has changed.';

  @override
  String get listingTransitionConflict =>
      'This action is unavailable in the current status. Refresh the listing.';

  @override
  String get listingExtended => 'The listing has been extended.';

  @override
  String get listingCancel => 'Cancel listing';

  @override
  String get helpDraftDiscard => 'Discard private draft';

  @override
  String get helpDraftDiscardTitle => 'Discard this private draft?';

  @override
  String get helpDraftDiscardBody =>
      'The draft and its listing photos will be removed. It will not be published.';

  @override
  String get listingCancelTitle => 'Cancel the listing?';

  @override
  String get listingCancelBody =>
      'The listing will close and accepted requests and reservations will be cancelled.';

  @override
  String listingCancelAcceptedWarning(int count) {
    return 'Accepted interactions: $count. Participants will be notified with the reason.';
  }

  @override
  String get listingCancelReason => 'Cancellation reason';

  @override
  String get listingCancelReasonRequired =>
      'Enter a reason: the listing already has accepted interactions.';

  @override
  String get listingCancelReasonMissing => 'Enter a cancellation reason.';

  @override
  String listingCancelReasonTooLong(int max) {
    return 'The reason is longer than $max characters.';
  }

  @override
  String get listingCancelReasonInvalid => 'Check the cancellation reason.';

  @override
  String get listingCancelConfirm => 'Cancel listing';

  @override
  String get listingCancelKeep => 'Keep';

  @override
  String get listingCancelled => 'Listing cancelled.';

  @override
  String listingCancelledByAuthor(String reason) {
    return 'The author cancelled: $reason';
  }

  @override
  String get interactionCancelOptionalReason =>
      'Cancellation reason (optional)';

  @override
  String get interactionCancelReasonVisibility =>
      'The other party can see this in the timeline.';

  @override
  String get interactionCancelTitle => 'Cancel the interaction?';

  @override
  String get interactionCancelBody =>
      'The request or reservation will be cancelled.';

  @override
  String get interactionLateCancellation =>
      'This is a late cancellation: it will be counted as late.';

  @override
  String get interactionCancellationApproval =>
      'The organiser must approve leaving.';

  @override
  String get interactionCancelKeep => 'Keep';

  @override
  String get interactionCancelConfirm => 'Cancel anyway';

  @override
  String get meetingTitle => 'Meeting';

  @override
  String get meetingNotScheduled => 'No meeting scheduled yet';

  @override
  String get meetingCurrent => 'Current meeting';

  @override
  String get meetingYourProposal => 'Your proposal';

  @override
  String get meetingNewProposal => 'New proposal';

  @override
  String meetingPlace(String place) {
    return 'Place: $place';
  }

  @override
  String get meetingAwaitingAnswer =>
      'Waiting for the other participant to respond';

  @override
  String get meetingAwaitingYourAnswer => 'Waiting for your response';

  @override
  String get meetingOpen => 'Open meeting';

  @override
  String get meetingAccept => 'Confirm';

  @override
  String get meetingReschedule => 'Reschedule';

  @override
  String get meetingSuggest => 'Suggest a time and place';

  @override
  String get meetingChangeProposal => 'Change proposal';

  @override
  String get meetingProposalNextStep =>
      'The other participant must confirm the proposal. Any current meeting stays in effect until then.';

  @override
  String get meetingFormTitle => 'Propose a meeting';

  @override
  String get meetingPlaceLabel => 'Meeting place';

  @override
  String get meetingDateLabel => 'Date';

  @override
  String get meetingTimeLabel => 'Time';

  @override
  String get meetingCampusZone => 'Campus time zone';

  @override
  String get meetingPlaceRequired => 'Enter a meeting place.';

  @override
  String get meetingTimeRequired => 'Choose a meeting time.';

  @override
  String get meetingTimePast => 'The time can\'t be in the past.';

  @override
  String get meetingSaveProposal => 'Send proposal';

  @override
  String get meetingDismiss => 'Cancel';

  @override
  String get meetingStale =>
      'The proposal has changed. Check the new time and place.';

  @override
  String get meetingStateConflict =>
      'A meeting can only be scheduled for an accepted interaction.';

  @override
  String get meetingTimeInvalid => 'Choose a time in the future.';

  @override
  String get meetingPlaceInvalid => 'Check the meeting place.';

  @override
  String get meetingUnavailable => 'The meeting is unavailable.';

  @override
  String get meetingConfirmed => 'Meeting confirmed.';

  @override
  String get meetingProposalSent => 'Proposal sent.';

  @override
  String get meetingCancelInteraction => 'Cancel interaction';

  @override
  String get meetingCancelTitle => 'Cancel the interaction?';

  @override
  String get meetingCancelBody =>
      'The meeting and its reminders will be cancelled.';

  @override
  String get meetingCancelKeep => 'Keep';

  @override
  String get meetingCancelConfirm => 'Cancel';

  @override
  String get noMeetingTitle => 'Without a meeting';

  @override
  String get noMeetingBothConfirm =>
      'Both participants confirm that the interaction took place without a meeting.';

  @override
  String get noMeetingOpen => 'Open confirmation';

  @override
  String get noMeetingIntro =>
      'Confirm that the interaction took place without a meeting. It is completed after both participants agree.';

  @override
  String get noMeetingConfirm => 'Confirm without a meeting';

  @override
  String get noMeetingYourConsent => 'Your consent';

  @override
  String get noMeetingOtherConsent => 'The other participant\'s consent';

  @override
  String noMeetingConfirmedAt(String time) {
    return 'Confirmed $time';
  }

  @override
  String get noMeetingNotConfirmed => 'Not yet';

  @override
  String get noMeetingWaiting => 'Waiting for the other participant.';

  @override
  String get noMeetingRefresh => 'Refresh';

  @override
  String get noMeetingCompletedStatus => 'Completed without a meeting';

  @override
  String get noMeetingCompleted =>
      'The interaction is completed without a meeting.';

  @override
  String noMeetingAgreedAt(String time) {
    return 'Agreed time: $time';
  }

  @override
  String noMeetingCompletedAt(String time) {
    return 'Completed: $time';
  }

  @override
  String get noMeetingSent => 'Consent sent.';

  @override
  String get noMeetingUnavailable =>
      'This interaction cannot be completed without a meeting.';

  @override
  String get noMeetingForbidden => 'You cannot confirm this interaction.';

  @override
  String get mySectionDrafts => 'Drafts';

  @override
  String get mySectionActive => 'Active';

  @override
  String get mySectionBusy => 'Reserved';

  @override
  String get activityAll => 'All';

  @override
  String get activityNext => 'Next up';

  @override
  String get activityParticipationEmpty => 'No participation in this section.';

  @override
  String get activityEmptyPage => 'No matching tasks on this page.';

  @override
  String activityMeetingAt(String time) {
    return 'Meeting: $time';
  }

  @override
  String activityHoldUntil(String time) {
    return 'Reservation ends: $time';
  }

  @override
  String activityResponseBy(String time) {
    return 'Response due: $time';
  }

  @override
  String get listingKindGiveaway => 'Giveaway';

  @override
  String get favoritesTitle => 'Favorites';

  @override
  String get favoritesEmpty => 'No favorites yet';

  @override
  String get favoriteAdd => 'Add to favorites';

  @override
  String get favoriteRemove => 'Remove from favorites';

  @override
  String get favoriteUnavailable => 'Listing unavailable';

  @override
  String get savedCopy => 'Offline: showing saved data';

  @override
  String participationStage(String stage) {
    return 'Stage: $stage';
  }

  @override
  String get timelineTitle => 'Interaction history';

  @override
  String get activityHistory => 'History';

  @override
  String get timelineOpen => 'History';

  @override
  String get timelineEmpty => 'No events yet';

  @override
  String get timelineForbidden =>
      'Only the listing author and the participant can see this history.';

  @override
  String get timelineSystem => 'System';

  @override
  String get timelineYou => 'You';

  @override
  String get timelineParticipant => 'Participant';

  @override
  String get timelineRequested => 'Request sent';

  @override
  String get timelineTransition => 'Status changed';

  @override
  String get timelineAutoRejected => 'Request rejected automatically';

  @override
  String get timelineStageChanged => 'Stage changed';

  @override
  String get timelineMeetingProposed => 'Time proposed';

  @override
  String get timelineMeetingScheduled => 'Time agreed';

  @override
  String get timelineMeetingRescheduled => 'Time changed';

  @override
  String get timelineOther => 'Action';

  @override
  String timelineStatusChange(String from, String to) {
    return '$from → $to';
  }

  @override
  String timelineReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get timelineReasonHidden => 'The listing was hidden by moderation.';

  @override
  String get timelineViaAssistant => 'Via assistant';

  @override
  String get timelineOfflineQr => 'Offline QR';

  @override
  String get profilePhoto => 'Profile photo';

  @override
  String get profilePhotoChoose => 'Choose a photo';

  @override
  String get profilePhotoReplace => 'Change photo';

  @override
  String get profilePhotoCamera => 'Take a photo';

  @override
  String get profilePhotoRemove => 'Remove photo';

  @override
  String get profilePhotoUploading => 'Uploading the photo…';

  @override
  String get profilePhotoProcessing => 'Checking the photo…';

  @override
  String profilePhotoTooLarge(int megabytes) {
    return 'The file is larger than $megabytes MB, choose a smaller photo.';
  }

  @override
  String get profilePhotoRejected =>
      'This doesn\'t look like a photo: choose a JPEG, PNG, WebP or HEIC image.';

  @override
  String get profilePhotoTimeout =>
      'Checking the photo takes too long. Please try again.';

  @override
  String get profileSkills => 'Skills';

  @override
  String get profileSkillsCan => 'I can';

  @override
  String get profileSkillsWants => 'I want to learn';

  @override
  String get profileSkillsNone => 'None yet';

  @override
  String get profileSkillsEdit => 'Edit skills';

  @override
  String get profileSkillsAdd => 'Add';

  @override
  String get profileSkillsSearch => 'Find a skill';

  @override
  String get profileSkillsNotFound => 'Nothing found';

  @override
  String profileSkillRemove(String name) {
    return 'Remove “$name”';
  }

  @override
  String get profileSkillsUnavailable =>
      'Some skills are no longer available: remove them and save again.';

  @override
  String get profileNameChange => 'Change name';

  @override
  String get profileNameRule =>
      'Name changes are logged, and the next one won\'t be available right away. Use your real first and last names.';

  @override
  String profileNameNextChange(String date) {
    return 'Next name change: not before $date';
  }

  @override
  String profileNameTooSoon(String date) {
    return 'The name was changed recently. Next change: not before $date.';
  }

  @override
  String get profileSetupPhotoIntro =>
      'Add a photo so that people recognize you when you meet. You can skip this step.';

  @override
  String get profileSetupSkillsIntro =>
      'Mark what you can do and what you want to learn: it helps to find someone to swap skills with. You can skip this step.';

  @override
  String get profileSkip => 'Skip';

  @override
  String get profileDone => 'Done';

  @override
  String get feedSearch => 'Search listings';

  @override
  String get feedSearchClear => 'Clear search';

  @override
  String get feedSearchEmpty => 'No matching listings';

  @override
  String get listingsQueue => 'Queues and offers';

  @override
  String get waitlistJoin => 'Join queue';

  @override
  String get waitlistLeave => 'Leave queue';

  @override
  String waitlistPosition(int position) {
    return 'Your place in the queue: $position';
  }

  @override
  String get waitlistRefresh => 'Refresh position';

  @override
  String get waitlistWaiting => 'Waiting in the queue';

  @override
  String get waitlistEmpty =>
      'You are not in any queue and have no place offers';

  @override
  String get waitlistSection => 'Your queues';

  @override
  String get activityQueueError => 'The queue could not be loaded.';

  @override
  String get activityQueueLeft => 'You left the queue';

  @override
  String get activityQueueRemoved => 'Removed from the queue';

  @override
  String get activityQueueArchiveEmpty => 'No archived queue entries.';

  @override
  String get waitlistFree =>
      'A place is already free: reserve the item instead.';

  @override
  String get waitlistDuplicate => 'You are already in this queue.';

  @override
  String get waitlistParticipating =>
      'You already participate in this listing.';

  @override
  String get waitlistUnavailable => 'This listing has no queue.';

  @override
  String get waitlistOfferPending =>
      'The place is offered to another participant.';

  @override
  String get waitlistOfferMissing => 'This place offer is no longer active.';

  @override
  String get waitlistOfferExpired => 'The place offer has expired.';

  @override
  String get offerSection => 'Place offers';

  @override
  String get offerTitle => 'Place offer';

  @override
  String get offerOffered => 'A place is offered to you';

  @override
  String offerCountdown(String time) {
    return 'Offer expires in $time';
  }

  @override
  String get offerExpired => 'The offer has expired.';

  @override
  String get offerAccept => 'Confirm';

  @override
  String get offerDecline => 'Decline';

  @override
  String get offerConfirmed =>
      'Offer confirmed. The application is waiting for the author.';

  @override
  String get offerDeclined => 'Offer declined.';

  @override
  String get offerRevoked => 'The place offer was withdrawn.';

  @override
  String get offerUnavailable => 'This offer is no longer available.';

  @override
  String get offerOpenListing => 'Open listing';

  @override
  String get activityOfferClaimed => 'Offer accepted';

  @override
  String activityOfferBy(String time) {
    return 'Confirm by $time';
  }

  @override
  String get activityOfferHint =>
      'Confirm your place before the offer expires.';

  @override
  String get activityOfferOffline => 'Connect to respond to the offer.';

  @override
  String get realtimeConnecting => 'Connecting to realtime…';

  @override
  String get realtimeReconnecting => 'Realtime connection lost. Reconnecting…';

  @override
  String get realtimeConnected => 'Realtime connected';

  @override
  String get realtimeOffline => 'Realtime is offline';

  @override
  String get realtimeUpdating => 'Updating data…';

  @override
  String get realtimeSessionEnded => 'Your session has ended. Sign in again.';

  @override
  String get realtimeChannelForbidden =>
      'You no longer have access to this channel.';

  @override
  String get realtimeChannelInvalid => 'This channel is unavailable.';

  @override
  String get realtimeUnavailable =>
      'Realtime is temporarily unavailable. We will try again.';

  @override
  String get realtimeHistoryLost =>
      'Some events are no longer available; the data has been reloaded.';

  @override
  String get realtimeNetworkLost => 'No connection. Reconnecting…';

  @override
  String get realtimeError => 'Could not update realtime. Try again later.';

  @override
  String realtimeLastEvent(String time) {
    return 'Last event: $time';
  }

  @override
  String get pushGenericBody => 'You have a new notification.';

  @override
  String get notificationsTitle => 'Notifications';

  @override
  String get notificationsEmpty => 'No notifications yet';

  @override
  String get notificationsMarkAllRead => 'Mark all as read';

  @override
  String get notificationsNoScreen =>
      'There is no screen for this notification in the app yet.';

  @override
  String get notificationsUnread => 'Unread notification';

  @override
  String get notificationsImportant => 'Important notification';

  @override
  String get notificationsGrouped => 'Grouped';

  @override
  String notificationsUnreadCount(int count) {
    return 'Unread ($count)';
  }

  @override
  String get notificationsEarlier => 'Read';

  @override
  String get notificationsReading => 'Marking as read';

  @override
  String get notificationsLoadFailed => 'Could not load notifications';

  @override
  String notificationsRefreshFailed(String reason) {
    return 'Could not refresh notifications. $reason';
  }

  @override
  String notificationsReadFailed(String reason) {
    return 'Could not mark notifications as read. $reason';
  }

  @override
  String get notificationsEmptyDescription =>
      'New messages, responses and reminders will appear here.';

  @override
  String get notificationsLoadEarlier => 'Load earlier notifications';

  @override
  String get notificationsCategoryChat => 'Chats';

  @override
  String get notificationsCategoryOffers => 'Waitlist offers';

  @override
  String get notificationsCategoryMeetings => 'Meetings';

  @override
  String get notificationsCategoryListings => 'Listings';

  @override
  String get notificationsCategoryOther => 'Other notifications';

  @override
  String get notificationsOpenChat => 'Open chat';

  @override
  String get notificationsOpenOffer => 'View offer';

  @override
  String get notificationsOpenMeeting => 'View meeting';

  @override
  String get notificationsOpenInteraction => 'View interaction';

  @override
  String get notificationSettingsLoadFailed => 'Could not load settings';

  @override
  String get notificationSettingsInboxChannel => 'In-app inbox';

  @override
  String get notificationSettingsInboxChannelDescription =>
      'All notifications are available';

  @override
  String get notificationSettingsPushAllowed =>
      'System push notifications allowed';

  @override
  String get notificationSettingsPushBlocked =>
      'Push notifications are blocked by Android. Allow Campus notifications in your device settings.';

  @override
  String get notificationSettingsThisDevice => 'This device';

  @override
  String get notificationSettingsBrowser => 'Browser notifications';

  @override
  String get notificationSettingsBrowserTypes => 'Browser notification types';

  @override
  String get notificationSettingsBrowserTypesDescription =>
      'Choose which enabled types can also appear in a browser.';

  @override
  String get notificationSettingsBrowserEnable => 'Enable on this browser';

  @override
  String get notificationSettingsBrowserDisable => 'Disable on this browser';

  @override
  String get notificationSettingsBrowserBlocked =>
      'Allow notifications in your browser settings, then return here.';

  @override
  String get notificationSettingsBrowserUnavailable =>
      'Browser notifications are unavailable right now.';

  @override
  String get notificationSettingsBrowserUnsupported =>
      'This browser cannot receive push here. On iPhone or iPad, open Campus from the Home Screen.';

  @override
  String get notificationSettingsBrowserFailed =>
      'Could not update browser notifications.';

  @override
  String get notificationTrayOpen => 'Open';

  @override
  String get notificationTrayExit => 'Exit';

  @override
  String get notificationSettingsPushConsent => 'Push notification content';

  @override
  String get notificationSettingsPushConsentDescription =>
      'Without consent to transfer notification text, Android and browser push omit names and message text.';

  @override
  String get notificationSettingsMutedChats => 'Muted chats';

  @override
  String get notificationSettingsMutedChatsEmpty => 'No muted chats';

  @override
  String get notificationSettingsMutedChatsDescription =>
      'Chats appear here when you mute them.';

  @override
  String get notificationSettingsMutedChatsFailed =>
      'Could not load muted chats';

  @override
  String get notificationSettingsTitle => 'Notification settings';

  @override
  String get notificationSettingsChatTitle => 'Chat notifications';

  @override
  String get notificationSettingsChatSection => 'This chat';

  @override
  String get notificationSettingsChatDescription =>
      'Messages in this chat remain available in the app.';

  @override
  String get notificationSettingsMute => 'Mute this chat';

  @override
  String get notificationSettingsQuiet => 'Quiet hours';

  @override
  String get notificationSettingsQuietDescription =>
      'Important notifications from enabled types can still arrive during quiet hours.';

  @override
  String get notificationSettingsQuietEnabled => 'Enable quiet hours';

  @override
  String notificationSettingsZone(String zone) {
    return 'City time zone: $zone';
  }

  @override
  String get notificationSettingsStart => 'Start time';

  @override
  String get notificationSettingsEnd => 'End time';

  @override
  String notificationSettingsNextDay(String time) {
    return '$time (next day)';
  }

  @override
  String get notificationSettingsEqualTimes =>
      'Choose different start and end times.';

  @override
  String get notificationSettingsTypes => 'Delivery channels';

  @override
  String get notificationSettingsTypesDescription =>
      'Choose which types can send push and desktop notifications across your account.';

  @override
  String get notificationSettingsSave => 'Save changes';

  @override
  String get notificationSettingsSaved => 'Changes saved';

  @override
  String notificationSettingsSaveFailed(String reason) {
    return 'Could not save changes. $reason';
  }

  @override
  String get notificationSettingsConflict =>
      'The settings changed on another device. Review the current values and try again.';

  @override
  String get notificationSettingsChatForbidden =>
      'Only members of this chat can change its notifications.';

  @override
  String get notificationSettingsTypeUnavailable =>
      'This notification type is unavailable.';

  @override
  String get notificationTypeListingActivity => 'Activity on listings';

  @override
  String get notificationTypeListingCancelled => 'Listing cancellations';

  @override
  String get notificationTypeWaitlistJoined => 'New waitlist entries';

  @override
  String get notificationTypeWaitlistCleared => 'Waitlist cancellations';

  @override
  String get notificationTypeWaitlistOpen => 'Available places in a waitlist';

  @override
  String get notificationTypeOffer => 'Offers from a waitlist';

  @override
  String get notificationTypeOfferExpired => 'Expired waitlist offers';

  @override
  String get notificationTypePurchaseConditions => 'Group purchase changes';

  @override
  String get notificationTypePurchaseFixed => 'Group purchase confirmations';

  @override
  String get notificationTypePurchaseCancelled =>
      'Group purchase cancellations';

  @override
  String get notificationTypePurchaseReminder => 'Group purchase reminders';

  @override
  String get notificationTypeWithdrawalRequested =>
      'Purchase withdrawal requests';

  @override
  String get notificationTypeWithdrawalDecided =>
      'Purchase withdrawal decisions';

  @override
  String get notificationTypePurchasePayment => 'Group purchase payments';

  @override
  String get notificationTypeMeetingProposed => 'Meeting proposals';

  @override
  String get notificationTypeMeetingScheduled => 'Scheduled meetings';

  @override
  String get notificationTypeMeetingRescheduled => 'Rescheduled meetings';

  @override
  String get notificationTypeMeetingReminder => 'Meeting reminders';

  @override
  String get notificationTypeResponse => 'New responses';

  @override
  String get notificationTypeBooking => 'Booking changes';

  @override
  String get notificationTypeStatus => 'Status changes';

  @override
  String get notificationTypeMessage => 'New chat messages';

  @override
  String get notificationTypeDeadline => 'Deadline reminders';

  @override
  String get notificationTypeModeration => 'Moderation decisions';

  @override
  String get notificationTypeEvent => 'Event reminders';

  @override
  String get notificationTypeReturn => 'Return reminders';

  @override
  String notificationTypeOther(String type) {
    return 'Other notification type ($type)';
  }

  @override
  String get listingKindEvent => 'Event';

  @override
  String get eventCreate => 'New event';

  @override
  String get eventEdit => 'Edit event';

  @override
  String get eventStartsAt => 'Starts at';

  @override
  String get eventEndsAt => 'Ends at';

  @override
  String get eventLocation => 'Location';

  @override
  String eventLocationValue(String location) {
    return 'Location: $location';
  }

  @override
  String get eventCapacity => 'Seat limit';

  @override
  String eventSeatsLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Seats left: $count',
      one: 'Seats left: $count',
      zero: 'No seats left',
    );
    return '$_temp0';
  }

  @override
  String get eventNoSeats => 'No seats left';

  @override
  String get eventSignup => 'Sign up';

  @override
  String get eventRegistered => 'You are registered';

  @override
  String get eventQueued => 'You are in the queue';

  @override
  String get eventJoinQueue => 'Join the queue';

  @override
  String get eventCancelSignup => 'Cancel signup';

  @override
  String get eventParticipants => 'Registered participants';

  @override
  String get eventParticipantRegistered => 'Registered';

  @override
  String get eventParticipantsEmpty => 'No one has signed up yet';

  @override
  String get eventSignupClosed => 'Signup closed';

  @override
  String get eventTimeInvalid =>
      'The event must start in the future and end after its start.';

  @override
  String eventTimeRange(String start, String end) {
    return '$start — $end';
  }

  @override
  String get eventCapacityInvalid => 'The seat limit must be at least 1.';

  @override
  String eventCapacityBelowRegistered(int registered) {
    return 'The seat limit cannot be lower than the number of registered participants: $registered.';
  }

  @override
  String get eventCapacityConflict =>
      'The seat limit cannot be lower than the number of registered participants.';

  @override
  String get moreActions => 'More';

  @override
  String get listingKindExchange => 'Exchange';

  @override
  String get feedCreateExchange => 'Create an exchange listing';

  @override
  String get exchangeCreateTitle => 'New exchange listing';

  @override
  String get exchangeOfferTitle => 'Offers';

  @override
  String get exchangeOfferFormTitle => 'Offer your item';

  @override
  String get exchangeOfferDescriptionLabel => 'What you offer';

  @override
  String get exchangeOfferRequired => 'Describe what you offer.';

  @override
  String get exchangeOfferSend => 'Send offer';

  @override
  String get exchangeOfferSent => 'Offer sent.';

  @override
  String exchangeOfferMine(String description) {
    return 'Your offer: $description';
  }

  @override
  String get exchangeOfferListEmpty => 'No offers yet.';

  @override
  String get exchangeOfferAccept => 'Choose';

  @override
  String get exchangeOfferAccepted => 'Offer chosen.';

  @override
  String get exchangeOfferRejectedAnother => 'The author chose another offer.';

  @override
  String get exchangeOfferDuplicate =>
      'You already offered an item; wait for the author\'s answer.';

  @override
  String get exchangeOfferInvalid => 'Check the offer description.';

  @override
  String reservationTimeLeft(int hours, int minutes) {
    return 'Hold ends in $hours h $minutes min';
  }

  @override
  String reservationTimeLeftMinutes(int minutes) {
    return 'Hold ends in $minutes min';
  }

  @override
  String get reservationTimeLeftSoon => 'The hold ends in less than a minute.';

  @override
  String get reservationTimeLeftEnded => 'The hold has ended.';

  @override
  String get reservationMeetingHint => 'Schedule a meeting to keep the hold.';

  @override
  String reservationUntilMeeting(String time) {
    return 'The hold is extended until the meeting: $time';
  }

  @override
  String get reservationExpiredByDeadline =>
      'The hold expired: no meeting was scheduled in time.';

  @override
  String exchangeOfferItem(String description) {
    return 'Offers: $description';
  }

  @override
  String get listingKindSkill => 'Skill';

  @override
  String get listingEditorDetails => 'Details';

  @override
  String get listingEditorVisibility => 'Who can see it';

  @override
  String get listingEditorPreview => 'Preview';

  @override
  String get listingEditorTerms => 'Participation';

  @override
  String get listingEditorFree => 'Free';

  @override
  String get listingEditorCheckField => 'Check this value.';

  @override
  String get listingEditorCategoryInvalid => 'Choose an available category.';

  @override
  String get helpEditorTask => 'What needs to be done?';

  @override
  String get skillDirection => 'Direction';

  @override
  String get skillCreateTitle => 'New skill listing';

  @override
  String get skillDirectionTeach => 'I can teach';

  @override
  String get skillDirectionLearn => 'I want to learn';

  @override
  String get skillDirectionRequired =>
      'Choose what you can teach or want to learn.';

  @override
  String get skillPublished => 'The skill listing has been published.';

  @override
  String get lessonOptionsTitle => 'Time options';

  @override
  String get lessonPropose => 'Offer a lesson';

  @override
  String get lessonProposeTitle => 'Lesson time';

  @override
  String get lessonRepeat => 'Another lesson';

  @override
  String lessonRepeatTitle(String name) {
    return 'Another lesson with $name';
  }

  @override
  String lessonCounterpart(String name) {
    return 'With: $name';
  }

  @override
  String get lessonProposalNextStep =>
      'The other participant will review your options and can confirm a time.';

  @override
  String lessonOptionsHint(int min, int max) {
    return 'Choose $min to $max time options.';
  }

  @override
  String lessonOptionNumber(int number) {
    return 'Option $number';
  }

  @override
  String get lessonAddOption => 'Add a time option';

  @override
  String get lessonRemoveOption => 'Remove option';

  @override
  String lessonOptionsTooFew(int min) {
    return 'Add at least $min time options.';
  }

  @override
  String lessonOptionsTooMany(int max) {
    return 'A lesson can have at most $max time options.';
  }

  @override
  String lessonOptionsInvalid(int min, int max) {
    return 'A lesson needs $min to $max time options in the future.';
  }

  @override
  String get lessonConflict =>
      'The lesson has already been answered. Refresh the listing.';

  @override
  String get lessonForbidden =>
      'Only the author and the participant can answer the lesson.';

  @override
  String get lessonOnline => 'Online';

  @override
  String get lessonOffline => 'In person';

  @override
  String get lessonOnlineSwitch => 'Online meeting';

  @override
  String get lessonPlaceLabel => 'Lesson place';

  @override
  String get lessonOptionProposed => 'Awaiting response';

  @override
  String get lessonOptionSelected => 'Selected';

  @override
  String get lessonOptionDeclined => 'Declined';

  @override
  String get lessonOptionByYou => 'Your option';

  @override
  String get lessonOptionByParticipant => 'Participant\'s option';

  @override
  String get lessonOptionByAuthor => 'Author\'s option';

  @override
  String get lessonAccept => 'Choose this time';

  @override
  String get lessonCounter => 'Offer another time';

  @override
  String get lessonCounterTitle => 'Another time';

  @override
  String get lessonSend => 'Send';

  @override
  String get lessonSent => 'Lesson offered.';

  @override
  String get lessonCounterSent => 'Another time offered.';

  @override
  String get lessonAccepted => 'Lesson scheduled.';

  @override
  String get lessonRepeated => 'Another lesson offered.';

  @override
  String get lessonNoOptions => 'There are no time options.';

  @override
  String get lessonAwaitingAnswer => 'Waiting for the author';

  @override
  String get lessonAwaitingYourAnswer => 'Waiting for your response';

  @override
  String get lessonAwaitingParticipant => 'Waiting for the participant';

  @override
  String lessonResponseDue(String time) {
    return 'Answer by $time';
  }

  @override
  String get meetingOnline => 'Online meeting';

  @override
  String get listingKindHelp => 'Help request';

  @override
  String get feedCreateHelp => 'Ask for help';

  @override
  String get helpCreateTitle => 'New help request';

  @override
  String get helpPublished => 'The help request has been published.';

  @override
  String get helpDeadline => 'Relevant until';

  @override
  String get helpDeadlinePast => 'Choose a future deadline.';

  @override
  String get helpDeadlineInvalid =>
      'The deadline must be in the future and no later than the listing lifetime.';

  @override
  String get helpRespond => 'Respond';

  @override
  String get helpResponded => 'Response sent.';

  @override
  String get helpApplicationPending =>
      'Your response is waiting for the author.';

  @override
  String get helpReserve => 'Reserve';

  @override
  String get helpReserveNotice =>
      'An executor is already selected; you remain in the reserve.';

  @override
  String get helpExecutor => 'Executor';

  @override
  String get helpYouAreExecutor => 'You are the executor.';

  @override
  String get helpSelectExecutor => 'Choose executor';

  @override
  String get helpSelected => 'The executor has been selected.';

  @override
  String get helpConflict =>
      'The help request has already changed. Refresh the listing.';

  @override
  String get helpForbidden => 'You cannot act on this help request.';

  @override
  String get helpSelectionConflict =>
      'The responses changed while you were acting. Refresh to see whether an executor has already been selected.';

  @override
  String get helpExecutorFound => 'Executor selected';

  @override
  String helpSelectedExecutor(String name) {
    return 'Executor: $name';
  }

  @override
  String get helpResponsesClosed =>
      'An executor has been selected. New responses are closed.';

  @override
  String get helpRefreshRequest => 'Refresh request';

  @override
  String get helpViewResponses => 'View responses';

  @override
  String get skillViewLessons => 'View lessons';

  @override
  String get helpNoResponses => 'No responses yet.';

  @override
  String get skillNoLessons => 'No lessons yet.';

  @override
  String get helpResponseSelectionHint =>
      'Choose one executor. Other responses stay in reserve.';

  @override
  String get helpIncoming => 'Responses';

  @override
  String helpDeadlineHint(int days) {
    return 'Not later than the listing lifetime ($days days).';
  }

  @override
  String helpDeadlineTooLate(int days) {
    return 'The deadline cannot be later than $days days.';
  }

  @override
  String helpRelevantUntil(String date) {
    return 'Relevant until $date';
  }

  @override
  String get chatsEmptyTitle => 'No chats yet';

  @override
  String get chatsPhotoPreview => 'Photo';

  @override
  String get chatsReconnecting =>
      'Reconnecting… Saved chats are still available.';

  @override
  String get chatSearchUpdating => 'Searching for messages…';

  @override
  String get chatSearchAnotherQuery => 'Try a different word or phrase.';

  @override
  String get chatsTitle => 'Chats';

  @override
  String get chatsEmpty => 'Write to the author of a listing to start a chat.';

  @override
  String get chatsNoMessages => 'No messages yet';

  @override
  String get chatsUnnamed => 'Chat';

  @override
  String get chatTitle => 'Chat';

  @override
  String get chatTyping => 'Typing…';

  @override
  String get chatGroupTyping => 'Someone is typing…';

  @override
  String get chatsNoUnreadMessages => 'No unread messages';

  @override
  String chatsUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count unread messages',
      one: '$count unread message',
    );
    return '$_temp0';
  }

  @override
  String get chatIncomingRead => 'Read by you';

  @override
  String get chatOutgoingRead => 'Read by recipient';

  @override
  String get chatGroupInputHint => 'Message the group';

  @override
  String get chatOpenContext => 'Open linked listing';

  @override
  String get chatListingContext => 'Linked listing';

  @override
  String get chatPhotoReady => 'Photo ready';

  @override
  String get chatEmpty => 'No messages yet. Say hello.';

  @override
  String get chatInputHint => 'Message';

  @override
  String get chatSend => 'Send';

  @override
  String get chatVoiceRecord => 'Record voice message';

  @override
  String get chatVoicePermission => 'Allow microphone access';

  @override
  String get chatVoicePermissionWait => 'Waiting for microphone permission';

  @override
  String get chatVoiceStart => 'Starting recording…';

  @override
  String get chatVoiceStop => 'Stop recording';

  @override
  String get chatVoiceStopWait => 'Finishing recording…';

  @override
  String get chatVoiceType => 'Voice message';

  @override
  String get chatVoicePlay => 'Play voice message';

  @override
  String get chatVoicePause => 'Pause voice message';

  @override
  String get chatVoicePosition => 'Playback position';

  @override
  String get chatVoiceDiscard => 'Discard recording';

  @override
  String get chatVoiceRetry => 'Try again';

  @override
  String get chatVoiceUnavailable => 'Voice message is unavailable. Try again.';

  @override
  String get chatVoiceSending => 'Sending voice message…';

  @override
  String get chatVoiceNotDelivered =>
      'Delivery was not confirmed. You can retry.';

  @override
  String get chatMessageEmpty => 'Enter a message.';

  @override
  String chatMessageTooLong(int max) {
    return 'The message is longer than $max characters.';
  }

  @override
  String get chatMessageSending => 'Sending…';

  @override
  String get chatMessageWaiting => 'Waiting to be sent';

  @override
  String get chatMessageFailed => 'Not sent';

  @override
  String get chatMessageRetry => 'Retry';

  @override
  String get chatMessageDiscard => 'Delete';

  @override
  String get chatLoadMoreFailed => 'Could not load more chats.';

  @override
  String get chatLoadOlderFailed => 'Could not load earlier messages.';

  @override
  String get chatSyncFailed => 'Could not refresh the chat.';

  @override
  String get chatLoadOlder => 'Show earlier';

  @override
  String get chatStart => 'Write a message';

  @override
  String get chatGroupOpen => 'Open group chat';

  @override
  String get chatGroupMembers => 'Members';

  @override
  String get chatGroupOrganizer => 'Organizer';

  @override
  String get chatEventGroup => 'Event group chat';

  @override
  String get chatPurchaseGroup => 'Purchase group chat';

  @override
  String get chatGroupFormerMember => 'Former member';

  @override
  String chatGroupLoadFailed(String error) {
    return 'Could not load the group chat. $error';
  }

  @override
  String get chatNotFound => 'Chat unavailable';

  @override
  String get chatForbiddenAlumni => 'Alumni can write only in existing chats.';

  @override
  String get chatFailureConflict =>
      'This message was already sent with different text.';

  @override
  String get chatFailureInvalid => 'The message was not sent: check the text.';

  @override
  String get chatFailureRateLimited => 'Too many messages. Try again later.';

  @override
  String get chatFailureNetwork =>
      'No network. The message will be sent when the connection returns.';

  @override
  String get chatFailureForbidden => 'You can\'t write in this chat.';

  @override
  String get chatFailureUnauthorized =>
      'Your session has expired. Sign in again.';

  @override
  String get chatFailureServer =>
      'The message was not sent: the server is unavailable.';

  @override
  String get chatFailureUnexpected => 'The message was not sent. Try again.';

  @override
  String get chatSharedTitle => 'Shared content';

  @override
  String get chatSharedMedia => 'Media';

  @override
  String get chatSharedLinks => 'Links';

  @override
  String get chatSharedSearch => 'Search shared content';

  @override
  String get chatSharedEmptyWindow =>
      'No matches in this batch. More messages may be available.';

  @override
  String get chatSharedEmpty => 'No shared content found.';

  @override
  String get chatSharedUnavailable => 'Shared content is no longer available.';

  @override
  String get chatSharedRefreshHint =>
      'Search or refresh to see current shared content.';

  @override
  String get chatSharedOpenSource => 'Open original message';

  @override
  String get chatSharedMore => 'More';

  @override
  String get chatSharedClose => 'Close';

  @override
  String chatSharedPhotos(int count) {
    return '$count photos';
  }

  @override
  String get chatSearchTitle => 'Search chats';

  @override
  String get chatSearchHint => 'Word or phrase';

  @override
  String get chatSharedFiles => 'Files';

  @override
  String get chatSharedFileSearch => 'Search by filename';

  @override
  String get chatSearchClear => 'Clear search';

  @override
  String get chatSearchPrompt =>
      'Type a word or phrase to find messages in your chats.';

  @override
  String chatSearchEmpty(String query) {
    return 'Nothing found for “$query”.';
  }

  @override
  String get chatSearchFailed => 'Could not search chats. Try again.';

  @override
  String get chatSearchNetwork =>
      'No network. Check the connection and search again.';

  @override
  String get chatSearchTooLong => 'The search query is too long. Shorten it.';

  @override
  String get chatSearchLoadMore => 'Load more';

  @override
  String get chatSearchLoadMoreFailed => 'Could not load more results.';

  @override
  String get chatSearchMessageUnavailable =>
      'The found message is no longer available.';

  @override
  String get profileChats => 'My chats';

  @override
  String get listingKindPurchase => 'Group purchase';

  @override
  String get purchaseCreateTitle => 'New group purchase';

  @override
  String get purchasePublished => 'The group purchase has been published.';

  @override
  String get purchasePrice => 'Price per unit';

  @override
  String get purchasePriceInvalid =>
      'Enter a positive price with at most two decimal places.';

  @override
  String get purchaseMinUnits => 'Minimum volume';

  @override
  String get purchaseMaxUnits => 'Maximum volume';

  @override
  String get purchaseMinInvalid => 'The volume must be at least 1.';

  @override
  String purchaseMaxBelowMin(int min) {
    return 'The maximum cannot be below the minimum ($min).';
  }

  @override
  String get purchaseCollectionDeadline => 'Collect until';

  @override
  String get purchaseDeadlinePast => 'Choose a future collection deadline.';

  @override
  String purchaseDeadlineTooLate(int days) {
    return 'The collection deadline cannot be later than $days days.';
  }

  @override
  String get purchaseStageCollecting => 'Collecting shares';

  @override
  String get purchaseStageFixed => 'Composition fixed';

  @override
  String get purchaseStageCancelled => 'Purchase cancelled';

  @override
  String purchaseUnitPriceValue(String price) {
    return 'Price per unit: $price';
  }

  @override
  String purchaseCollected(int taken, int limit) {
    return 'Collected $taken of $limit units';
  }

  @override
  String purchaseMinimumValue(int min) {
    return 'Minimum volume: $min units';
  }

  @override
  String purchaseFixedUnitsValue(int units) {
    return 'Fixed: $units units';
  }

  @override
  String purchaseCollectionDeadlineValue(String date) {
    return 'Collect until $date';
  }

  @override
  String get purchaseShareTitle => 'Your share';

  @override
  String purchaseShareAvailable(int available) {
    return 'Available: $available units';
  }

  @override
  String get purchaseShareInput => 'Units';

  @override
  String purchaseShareAmount(String amount) {
    return 'Amount: $amount';
  }

  @override
  String purchaseNewAmount(String amount) {
    return 'New amount: $amount';
  }

  @override
  String get purchaseShareJoin => 'Take a share';

  @override
  String get purchaseShareJoined => 'You took a share of the purchase.';

  @override
  String get purchaseShareChange => 'Change share';

  @override
  String get purchaseShareChanged => 'The share has been changed.';

  @override
  String get purchaseShareLeave => 'Leave purchase';

  @override
  String get purchaseShareLeft => 'You left the purchase.';

  @override
  String purchaseShareUnits(int units) {
    return 'Share: $units units';
  }

  @override
  String get purchaseShareNoUnits => 'No units are left.';

  @override
  String get purchaseUnitsPositive => 'Enter at least one unit.';

  @override
  String purchaseUnitsUnavailable(int available) {
    return 'Only $available units are available.';
  }

  @override
  String get purchaseLeaveApprovalRequired =>
      'After the composition is fixed, leaving needs the organiser\'s approval.';

  @override
  String get purchaseLeaveRequest => 'Request to leave';

  @override
  String get purchaseLeaveRequestSent =>
      'The leave request has been sent to the organiser.';

  @override
  String get purchaseLeaveRequestPending =>
      'The leave request is waiting for the organiser.';

  @override
  String get purchaseLeaveCancel => 'Cancel request';

  @override
  String get purchaseLeaveRequestCancelled =>
      'The leave request has been cancelled.';

  @override
  String get purchaseCompositionTitle => 'Purchase composition';

  @override
  String get purchaseCompositionEmpty => 'Nobody has taken a share yet.';

  @override
  String purchaseCompositionTotal(int units, String amount) {
    return 'Total: $units units, $amount';
  }

  @override
  String get purchaseLeaveRequestedBy => 'Asked to leave';

  @override
  String get purchaseLeaveApprove => 'Approve leave';

  @override
  String get purchaseLeaveReject => 'Reject';

  @override
  String get purchaseLeaveApproved => 'The leave has been approved.';

  @override
  String get purchaseLeaveRejected => 'The leave request has been rejected.';

  @override
  String get purchaseShareExists =>
      'You already have a share of this purchase.';

  @override
  String get purchaseVolumeInvalid =>
      'Check the price and volume bounds of the purchase.';

  @override
  String get purchaseDeadlineInvalid =>
      'The collection deadline must be in the future and no later than the listing lifetime.';

  @override
  String get purchaseLeaveRequestMissing => 'There is no leave request.';

  @override
  String get purchaseNotFixed => 'The purchase composition is not fixed yet.';

  @override
  String get purchaseCapacityConflict =>
      'The purchase volume has already changed. Refresh the card.';

  @override
  String get purchaseCollectionClosed => 'The collection is closed.';

  @override
  String get purchaseManageShare => 'Change your share on the purchase card.';

  @override
  String get profilePrivacy => 'Privacy';

  @override
  String get messagePolicyTitle => 'Who can message me';

  @override
  String get messagePolicyIntro => 'This setting applies on all your devices.';

  @override
  String get messagePolicyAll => 'Everyone';

  @override
  String get messagePolicyAllHint =>
      'Any student or employee can start a personal chat with you.';

  @override
  String get messagePolicyRelated =>
      'Only people with a listing or interaction';

  @override
  String get messagePolicyRelatedHint =>
      'Only people who share a listing or a started interaction with you can write.';

  @override
  String get blockedUsersTitle => 'Blocked users';

  @override
  String get blockedUsersEmpty => 'No one is blocked yet.';

  @override
  String get blockedUsersHint =>
      'When you unblock someone, your message settings apply again.';

  @override
  String blockedUsersBlockedAt(String date) {
    return 'Blocked on $date';
  }

  @override
  String get blockedUsersMore => 'Load more';

  @override
  String get blockedUsersUnblock => 'Unblock';

  @override
  String get chatBlock => 'Block';

  @override
  String get chatUnblock => 'Unblock';

  @override
  String get chatBlockTitle => 'Block this user?';

  @override
  String get chatBlockExplanation =>
      'New personal messages and responses in both directions will be unavailable. Started interactions and the chat history stay available.';

  @override
  String get chatBlockCancel => 'Cancel';

  @override
  String get chatBlocked => 'The user is blocked.';

  @override
  String get chatUnblocked => 'The user is unblocked.';

  @override
  String get chatBlockedNotice =>
      'You blocked this user. New messages are unavailable.';

  @override
  String get chatUnavailable =>
      'Personal messaging with this user is unavailable.';

  @override
  String get chatMessageEdited => 'edited';

  @override
  String get chatReply => 'Reply';

  @override
  String get chatReplyCancel => 'Cancel reply';

  @override
  String get chatQuoteDeleted => 'Message deleted';

  @override
  String get chatEdit => 'Edit';

  @override
  String get chatDelete => 'Delete message';

  @override
  String get chatEditTitle => 'Edit message';

  @override
  String get chatDeleteTitle => 'Delete message?';

  @override
  String get chatDeleteExplanation =>
      'The text disappears for the other participant. A hidden copy is kept for 30 days for complaints only.';

  @override
  String get chatCancel => 'Cancel';

  @override
  String get chatSave => 'Save';

  @override
  String get chatEditFailed => 'Could not edit the message. Try again.';

  @override
  String get chatDeleteFailed => 'Could not delete the message. Try again.';

  @override
  String get chatMessageDeleted => 'The message is already deleted.';

  @override
  String get chatMessageUnavailable => 'The message is no longer available.';

  @override
  String get chatActionForbidden =>
      'The action is unavailable: your permissions changed.';

  @override
  String get chatPhotoInvalid =>
      'The photo was not processed or expired. Add it again.';

  @override
  String get chatPhotoExpired => 'The photo upload expired. Add it again.';

  @override
  String get chatAttachmentAdd => 'Add attachment';

  @override
  String get chatDocumentChoose => 'Choose a document';

  @override
  String get chatDocumentRemove => 'Remove document';

  @override
  String get chatDocumentCancel => 'Cancel upload';

  @override
  String get chatDocumentRetry => 'Retry sending';

  @override
  String get chatDocumentUnsupported => 'Choose a PDF or TXT file.';

  @override
  String get chatDocumentTooLarge => 'Choose a file no larger than 10 MiB.';

  @override
  String get chatDocumentFailed => 'Could not prepare or upload the document.';

  @override
  String get chatDocumentSave => 'Save document';

  @override
  String get chatDocumentSaveFailed => 'Could not save the document.';

  @override
  String chatDocumentBytes(int size) {
    return '$size bytes';
  }

  @override
  String chatDocumentPending(int count) {
    return '$count documents pending';
  }

  @override
  String get chatPhotoAdd => 'Attach a photo';

  @override
  String get chatPhotoFailed => 'Could not upload the photo';

  @override
  String get chatPhotoWait => 'Wait for the photos to be processed.';

  @override
  String get chatPhotoFix => 'Remove or retry the failed photos.';

  @override
  String get chatPhotosUnavailable => 'Photos are unavailable.';

  @override
  String get chatYou => 'You';

  @override
  String get attendanceOrganizerRole => 'Organizer';

  @override
  String get attendanceParticipantRole => 'Participant';

  @override
  String get attendanceOnlineRequired =>
      'A connection is needed to record attendance.';

  @override
  String get attendanceFindParticipant => 'Find a participant';

  @override
  String get attendanceNoMatches => 'No matching marks.';

  @override
  String get attendanceScanCamera => 'Scan QR code';

  @override
  String get attendanceManualCode => 'Enter code manually';

  @override
  String get attendancePresent => 'Present';

  @override
  String get attendanceShowQr => 'Show event QR code';

  @override
  String get attendanceReloadEvent => 'Refresh event';

  @override
  String get attendanceTitle => 'Event attendance';

  @override
  String get attendanceManageAction => 'Participants\' attendance';

  @override
  String get attendanceOpenAction => 'Mark my attendance';

  @override
  String get attendanceUnavailable => 'Only events have attendance.';

  @override
  String get attendanceModeTitle => 'Attendance mode';

  @override
  String get attendanceModeSelf => 'Participants mark themselves';

  @override
  String get attendanceModeScan => 'The organizer marks participants';

  @override
  String get attendanceModeSelfHint =>
      'Show the code to participants: they enter it in the app.';

  @override
  String get attendanceModeScanHint =>
      'A participant shows a personal code, you mark them.';

  @override
  String get attendanceModeMissing =>
      'The organizer has not chosen an attendance mode yet.';

  @override
  String attendanceWindowBefore(String time) {
    return 'Attendance opens at $time.';
  }

  @override
  String attendanceWindowOpen(String time) {
    return 'Attendance is open until $time.';
  }

  @override
  String get attendanceWindowAfter =>
      'Attendance is closed: the event has ended.';

  @override
  String get attendanceCodeTitle => 'Organizer\'s code';

  @override
  String get attendanceCodeHint =>
      'Show this code to participants: it refreshes automatically.';

  @override
  String get attendanceParticipantCodeTitle => 'Your code';

  @override
  String get attendanceParticipantCodeHint =>
      'Show this code to the organizer. It refreshes automatically.';

  @override
  String attendanceCodeExpires(int seconds) {
    return 'The code refreshes in $seconds s.';
  }

  @override
  String get attendanceCodeCopy => 'Copy code';

  @override
  String get attendanceCodeRefresh => 'Show a new code';

  @override
  String get attendanceCodeCopied => 'Code copied.';

  @override
  String get attendanceCodeRequired => 'Enter the code.';

  @override
  String get attendanceOrganizerCodeLabel => 'Organizer\'s code';

  @override
  String get attendanceParticipantCodeLabel => 'Participant\'s personal code';

  @override
  String get attendanceSelfHint => 'Enter the code the organizer shows.';

  @override
  String get attendanceScanHint => 'Enter the participant\'s personal code.';

  @override
  String get attendanceSubmitSelf => 'Mark me present';

  @override
  String get attendanceSubmitScan => 'Mark participant';

  @override
  String get attendanceSelfMarked => 'You are marked at the event.';

  @override
  String get attendanceSelfAlreadyMarked =>
      'You are already marked at the event.';

  @override
  String attendanceScanMarked(String name) {
    return '$name is marked present.';
  }

  @override
  String attendanceScanAlreadyMarked(String name) {
    return '$name is already marked.';
  }

  @override
  String get attendanceListTitle => 'Marked participants';

  @override
  String attendanceListCount(int count) {
    return 'Marked: $count';
  }

  @override
  String get attendanceListEmpty => 'Nobody has been marked yet.';

  @override
  String get attendanceRefreshList => 'Refresh the list';

  @override
  String get attendanceRemoved => 'mark removed';

  @override
  String get attendanceRemovedDone => 'The mark was removed.';

  @override
  String get attendanceRemove => 'Remove mark';

  @override
  String get attendanceNoLongerRegistered => 'no longer registered';

  @override
  String get attendanceMethodSelf => 'Self-marking';

  @override
  String get attendanceMethodScan => 'Scanning';

  @override
  String get attendanceForbidden => 'Only the event organizer can do this.';

  @override
  String get attendanceNotRegistered =>
      'Only a registered participant can be marked.';

  @override
  String get attendanceModeConflict =>
      'The event has switched to another attendance mode.';

  @override
  String get attendanceCodeInvalid => 'The code does not belong to this event.';

  @override
  String get offlineQrAnotherCode => 'Use another QR code';

  @override
  String get offlineQrSavedScan => 'Saved scan';

  @override
  String get offlineQrTitle => 'Offline confirmation';

  @override
  String get offlineQrEntry => 'Use offline QR';

  @override
  String get offlineQrHint => 'The participant with a connection should scan.';

  @override
  String get offlineQrAndroidOnly => 'Offline QR is available on Android.';

  @override
  String get offlineQrPrepareTitle => 'Prepare in advance';

  @override
  String get offlineQrPrepare => 'Prepare device';

  @override
  String get offlineQrPrepareHint =>
      'Connect to the internet to prepare this device to show offline codes.';

  @override
  String get offlineQrShow => 'Show offline QR';

  @override
  String get offlineQrShowHint =>
      'Show this code to the other participant to scan.';

  @override
  String get offlineQrScan => 'Scan offline QR';

  @override
  String get offlineQrScanHint =>
      'Point the camera at the other participant’s offline QR code.';

  @override
  String get offlineQrOnlineCode => 'Use the online scanner for this code.';

  @override
  String get offlineQrSwapRoles =>
      'Ask the other participant for an offline QR code, or swap roles so the person with a connection scans.';

  @override
  String get offlineQrSave => 'Save scan';

  @override
  String get offlineQrDiscard => 'Cancel';

  @override
  String get offlineQrConfirmHint =>
      'Check the action before saving the scan for server verification.';

  @override
  String get offlineQrPending => 'Waiting to send';

  @override
  String get offlineQrPendingHint =>
      'The scan is saved on this device. We’ll send it to the server when the connection returns.';

  @override
  String get offlineQrAlreadyConfirmed => 'Action already confirmed';

  @override
  String get offlineQrConfirmed => 'Confirmed by the server';

  @override
  String get offlineQrConfirmedHint =>
      'Open the task to see the current status.';

  @override
  String get offlineQrRejected => 'Scan rejected';

  @override
  String get offlineQrRetryConnection => 'Check connection';

  @override
  String get offlineQrOpenTask => 'Open task';

  @override
  String get offlineQrCompleteAction => 'Confirm the meeting';

  @override
  String get offlineQrHandoverAction => 'Confirm loan handover';

  @override
  String get offlineQrReturnAction => 'Confirm loan return';

  @override
  String get offlineQrKeyInvalid =>
      'The device key is invalid or revoked. Ask the other participant for a new code.';

  @override
  String get offlineQrConflict =>
      'This confirmation ID is already used for a different code. Ask for a new code.';

  @override
  String get offlineQrAcceptanceUnknown =>
      'The server could not verify when the task was accepted. Check the task history.';

  @override
  String offlineQrExpires(String time) {
    return 'Valid until $time';
  }

  @override
  String get attendanceCodeExpired =>
      'The code has expired. Ask for a new one.';

  @override
  String get attendanceNotFound => 'This participant has no mark.';

  @override
  String get qrConfirmationTitle => 'Meeting confirmation';

  @override
  String get qrConfirmationHint =>
      'One participant shows a code. The other scans or enters it.';

  @override
  String get qrShowOpen => 'Show QR code';

  @override
  String get qrScanOpen => 'Scan QR code';

  @override
  String get qrPresenterTitle => 'Meeting QR code';

  @override
  String get qrPresenterIntro =>
      'Show this code to the other participant: they confirm the meeting by scanning it. The code refreshes automatically.';

  @override
  String qrPresenterValidUntil(String time) {
    return 'The code is valid until $time';
  }

  @override
  String get qrPresenterRefresh => 'Refresh the code';

  @override
  String get qrPresenterCompleted => 'The meeting is confirmed with a QR code.';

  @override
  String get qrPresenterAlreadyCompleted =>
      'The interaction is already completed in another way.';

  @override
  String get qrPresenterNotAccepted =>
      'Only an accepted interaction can be confirmed.';

  @override
  String get qrPresenterUnavailable =>
      'This interaction cannot be completed with a QR code.';

  @override
  String get qrScannerTitle => 'Scan a QR code';

  @override
  String get qrScannerIntro =>
      'Point the camera at the QR code shown by the other participant.';

  @override
  String get qrScannerSending => 'Confirming the meeting…';

  @override
  String get qrScannerSuccess => 'Meeting confirmed';

  @override
  String get qrScannerAlreadyConfirmed =>
      'The meeting is already confirmed with a QR code.';

  @override
  String get qrScannerAlreadyCompleted =>
      'The interaction is already completed in another way.';

  @override
  String get qrScannerNotAccepted =>
      'The interaction is not accepted and cannot be confirmed.';

  @override
  String get qrScannerUnavailable =>
      'This interaction cannot be confirmed with a QR code.';

  @override
  String get qrScannerScanAgain => 'Scan another code';

  @override
  String get qrScannerCameraDenied =>
      'No camera access. Allow the camera in the app settings.';

  @override
  String get qrScannerCameraError => 'The camera could not be started.';

  @override
  String get qrScannerCameraUnsupported =>
      'Camera scanning is not available on this device.';

  @override
  String get qrScannerMalformed => 'This is not a meeting confirmation code.';

  @override
  String get qrScannerWrongInteraction =>
      'The code belongs to another interaction.';

  @override
  String get qrScannerOwnCode =>
      'This is your code: show it to the other participant and let them scan it.';

  @override
  String get qrScannerExpired => 'The code has expired. Ask for a new one.';

  @override
  String get qrScannerNotYetValid =>
      'The code time is ahead of the server. Ask to refresh the code.';

  @override
  String get qrScannerBeforeAcceptance =>
      'The code was formed before the interaction was accepted. Ask for a new one.';

  @override
  String get qrScannerUnknownKey =>
      'The device key is not valid. Ask to refresh the code on the showing device.';

  @override
  String get qrScannerUsed =>
      'This code has already been used. Ask for a new one.';

  @override
  String get qrScannerNotParticipant =>
      'You are not a participant of this interaction and cannot confirm it.';

  @override
  String get qrScannerSameParticipant =>
      'The showing participant cannot confirm their own code.';

  @override
  String get qrScannerStageUnavailable =>
      'Another stage of the interaction is being confirmed now.';

  @override
  String get qrScannerAfterNoShow =>
      'The interaction was marked as not held; this code cannot be used.';

  @override
  String get qrKeyConflict =>
      'The device key is already used by another session. Try again.';

  @override
  String get qrDone => 'Done';

  @override
  String qrCompletedAt(String time) {
    return 'Completed $time';
  }

  @override
  String get noShowSummaryTitle => 'The meeting did not take place';

  @override
  String get noShowSummaryHint =>
      'Say the meeting did not take place; a reason is required.';

  @override
  String get noShowSummaryWaiting => 'The mark will become available later.';

  @override
  String noShowOpensAt(String time) {
    return 'A no-show can be marked from $time.';
  }

  @override
  String get noShowAction => 'The meeting did not take place';

  @override
  String get noShowOpenResult => 'View the mark';

  @override
  String get noShowScreenTitle => 'The meeting did not take place';

  @override
  String get noShowIntro =>
      'Say the meeting did not take place if the other participant did not come. The reason is required and shown to them.';

  @override
  String get noShowBasisUnmarked => 'No marks yet';

  @override
  String get noShowBasisMarked => 'Marked by a participant';

  @override
  String get noShowBasisAutomatic => '“Did not take place” by the deadline';

  @override
  String get noShowBasisMutualDispute => 'Mutual marks: under dispute';

  @override
  String get noShowBasisCompleted => 'The meeting took place';

  @override
  String noShowAt(String time) {
    return 'Marked: $time';
  }

  @override
  String noShowWindowOpen(String time) {
    return 'A no-show can be marked until $time.';
  }

  @override
  String get noShowClosedMessage =>
      'No-show marking is closed: the interaction has already become “did not take place”.';

  @override
  String get noShowUnavailable =>
      'A no-show cannot be marked for this interaction.';

  @override
  String get noShowReasonHint => 'Why did the meeting not take place?';

  @override
  String get noShowReasonLabel => 'Reason';

  @override
  String get interactionReasonLabel => 'Reason';

  @override
  String get noShowAnswerLabel => 'Why the meeting did take place';

  @override
  String get noShowReasonRequired => 'Describe the reason for the no-show.';

  @override
  String get noShowMarkAction => 'Mark the no-show';

  @override
  String get noShowAnswerAction => 'Disagree: the meeting took place';

  @override
  String get noShowMarkedDone => 'The no-show was recorded.';

  @override
  String get noShowAnswerDone =>
      'Your answer was recorded; a moderator will decide the case.';

  @override
  String get noShowAlreadyMarked => 'You have already marked this meeting.';

  @override
  String get noShowNoAction => 'There is nothing for you to do here right now.';

  @override
  String get noShowDisputeOpenNotice =>
      'Both participants said the meeting did not take place. Neither no-show counts until a moderator decides.';

  @override
  String get noShowDisputeClosedNotice => 'The dispute is closed.';

  @override
  String get noShowLiftedAfterQr =>
      'The no-show was lifted: the meeting was confirmed later with a QR code.';

  @override
  String get noShowMarksTitle => 'Marks';

  @override
  String get noShowMarksEmpty => 'No marks yet.';

  @override
  String noShowMarkChargedTo(String name) {
    return 'Charged to: $name';
  }

  @override
  String noShowMarkBy(String name) {
    return 'Marked by: $name';
  }

  @override
  String get noShowMarkAutomatic => 'an automatic rule';

  @override
  String get noShowMarkCounted => 'counts';

  @override
  String get noShowMarkDisputed => 'suspended by a dispute';

  @override
  String get noShowMarkRemoved => 'removed';

  @override
  String noShowMarkReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String noShowRemovedAt(String time) {
    return 'removed $time';
  }

  @override
  String get noShowRefresh => 'Refresh';

  @override
  String get noShowChargedYou => 'you';

  @override
  String get noShowForbidden =>
      'Only the two participants of the interaction can mark a no-show.';

  @override
  String get noShowTooEarly =>
      'The meeting time is still recent: a no-show cannot be marked yet.';

  @override
  String get noShowStateConflict => 'The interaction can no longer be marked.';

  @override
  String get noShowReasonInvalid => 'The reason is empty or too long.';

  @override
  String get eventNoShowTitle => 'The event did not take place';

  @override
  String get eventNoShowAction => 'The event did not take place';

  @override
  String get eventNoShowResultAction => 'Event result';

  @override
  String get eventNoShowIntro =>
      'Registered participants decide whether the event took place. At a third of the registrations, rounded up, the organiser is charged a no-show instead.';

  @override
  String eventNoShowVotes(int votes, int threshold, int registered) {
    return 'Votes: $votes of $threshold needed · $registered registered';
  }

  @override
  String eventNoShowVoteOpensAt(String time) {
    return 'Voting opens at $time.';
  }

  @override
  String eventNoShowVoteClosesAt(String time) {
    return 'Voting is open until $time.';
  }

  @override
  String get eventNoShowVoteWindowClosed =>
      'Voting is closed: more than a week has passed since the event.';

  @override
  String get eventNoShowOptionalReason => 'Reason (optional)';

  @override
  String get eventNoShowReasonVisibility => 'Only you can see this reason.';

  @override
  String get eventNoShowVoteAction => 'Vote: it did not take place';

  @override
  String get eventNoShowVoted => 'You voted that the event did not take place.';

  @override
  String get eventNoShowVotedDone => 'Your vote was recorded.';

  @override
  String get eventNoShowNoVote => 'Voting is not available now.';

  @override
  String eventNoShowOrganizerCharged(String time) {
    return 'A no-show was charged to you: $time';
  }

  @override
  String get eventNoShowOrganizerClear => 'No no-show was charged to you.';

  @override
  String get eventNoShowDisputeAction => 'Dispute the no-show';

  @override
  String eventNoShowDisputeUntil(String time) {
    return 'You can dispute it until $time.';
  }

  @override
  String get eventNoShowDisputeOpen =>
      'The dispute is with a moderator: the no-show does not count until the decision.';

  @override
  String get eventNoShowDisputeResolved => 'The dispute is closed.';

  @override
  String get eventNoShowDisputeDone => 'The dispute was opened.';

  @override
  String get eventNoShowParticipantMarksTitle => 'No-shows of participants';

  @override
  String get eventNoShowParticipantMarksEmpty =>
      'No participant was charged a no-show.';

  @override
  String get eventNoShowParticipant => 'a participant';

  @override
  String get eventNoShowModerationNote =>
      'A moderator decides the dispute in the moderation panel; the decision is not shown in the app yet.';

  @override
  String get eventNoShowNotRegistered =>
      'Only a registered participant can vote.';

  @override
  String get eventNoShowForbidden =>
      'Only the organiser and the registered participants see the result.';

  @override
  String get eventNoShowUnavailable =>
      'The result is not available for this event.';

  @override
  String get eventNoShowVoteClosed => 'Voting is closed.';

  @override
  String get eventNoShowDisputeClosed => 'The dispute is already closed.';

  @override
  String get eventNoShowDisputeForbidden =>
      'Only the organiser can dispute the no-show of their event.';

  @override
  String get eventNoShowDisputeUnavailable =>
      'There is no charged no-show to dispute.';

  @override
  String get noShowOtherParticipant => 'the other participant';

  @override
  String get noShowAnswerHint =>
      'If the meeting did take place, answer: a mutual allegation opens a dispute for a moderator.';

  @override
  String get noShowLoanUnavailable =>
      'A loan cannot be marked as a no-show: the item was handed over. After the return deadline its owner marks it not returned.';

  @override
  String get listingKindLoan => 'Lending';

  @override
  String get loanCreateTitle => 'New loan listing';

  @override
  String get loanPeriodLabel => 'Return period, days';

  @override
  String loanPeriodHint(int max) {
    return 'From 1 to $max days';
  }

  @override
  String loanPeriodInvalid(int max) {
    return 'The return period must be from 1 to $max days';
  }

  @override
  String loanPeriodShort(int days) {
    return '$days d';
  }

  @override
  String loanPeriodValue(int days) {
    return 'Return period: $days days after the handover';
  }

  @override
  String loanPeriodFixed(int days) {
    return 'Return period set at publication: $days days';
  }

  @override
  String get loanCardTitle => 'Loan';

  @override
  String get loanStepAccepted => 'Accepted';

  @override
  String get loanStepIssued => 'Handed over';

  @override
  String get loanStepReturned => 'Returned';

  @override
  String loanReturnDue(String time) {
    return 'Return by $time';
  }

  @override
  String get loanOverdueChip => 'Overdue';

  @override
  String get loanShowHandover => 'Show handover QR';

  @override
  String get loanScanHandover => 'Scan handover QR';

  @override
  String get loanShowReturn => 'Show return QR';

  @override
  String get loanScanReturn => 'Scan return QR';

  @override
  String get loanHandoverHint =>
      'To use QR, the owner shows the code and the borrower scans it.';

  @override
  String get loanReturnHint =>
      'To use QR, the borrower shows the code and the owner scans it.';

  @override
  String get loanNotReturned => 'Item not returned';

  @override
  String loanNotReturnedUntil(String time) {
    return 'Available from $time';
  }

  @override
  String get loanNotReturnedConfirmTitle => 'Mark the item as not returned?';

  @override
  String get loanNotReturnedConfirmBody =>
      'The borrower gets a no-show and may dispute it. The item stays busy until the dispute is decided.';

  @override
  String get loanNotReturnedConfirm => 'Mark';

  @override
  String get loanNotReturnedKeep => 'Cancel';

  @override
  String get loanNotReturnedMarked =>
      'The owner marked the item as not returned.';

  @override
  String get loanBorrowerNoShow =>
      'The borrower did not return the item in time: a no-show was recorded.';

  @override
  String get loanDisputeOpen =>
      'The no-show is disputed; a moderator will decide.';

  @override
  String get loanDisputeWaiting =>
      'The borrower may dispute the no-show within the dispute window.';

  @override
  String get loanDispute => 'Dispute the no-show';

  @override
  String get loanDisputeTitle => 'Dispute the no-show';

  @override
  String get loanDisputeReason => 'Reason';

  @override
  String get loanDisputeReasonRequired => 'Describe the reason';

  @override
  String loanDisputeReasonInvalid(int max) {
    return 'The reason may be at most $max characters';
  }

  @override
  String get loanDisputeSend => 'Send';

  @override
  String get loanDisputeKeep => 'Cancel';

  @override
  String get loanDisputeClosed => 'The dispute window is closed.';

  @override
  String get loanDisputeForbidden =>
      'Only a participant of the interaction may dispute the no-show.';

  @override
  String get loanNoShowUnavailable => 'This no-show cannot be disputed.';

  @override
  String get loanQrAlreadyReturned => 'The item was already returned.';

  @override
  String get loanQrHandoverUnavailable =>
      'The handover is already confirmed or the loan is closed.';

  @override
  String get loanQrReturnUnavailable =>
      'The return is possible only after the handover.';

  @override
  String loanNotReturnedTooEarly(String time) {
    return 'The item can be marked not returned from $time.';
  }

  @override
  String get loanNotReturnedLater =>
      'The item cannot be marked not returned yet.';

  @override
  String get loanNotReturnedForbidden =>
      'Only the owner may mark the item as not returned.';

  @override
  String get loanNotReturnedUnavailable =>
      'Only a handed-over item can be marked as not returned.';

  @override
  String loanReturnedAt(String time) {
    return 'Returned $time';
  }

  @override
  String get loanQrHandoverPresenterTitle => 'Handover QR code';

  @override
  String get loanQrHandoverPresenterIntro =>
      'Show this code to the borrower: they confirm receiving the item.';

  @override
  String get loanQrReturnPresenterTitle => 'Return QR code';

  @override
  String get loanQrReturnPresenterIntro =>
      'Show this code to the owner: they confirm the return.';

  @override
  String get loanQrHandoverScanTitle => 'Scan the handover';

  @override
  String get loanQrHandoverScanIntro =>
      'Point the camera at the code the owner shows.';

  @override
  String get loanQrReturnScanTitle => 'Scan the return';

  @override
  String get loanQrReturnScanIntro =>
      'Point the camera at the code the borrower shows.';

  @override
  String get loanQrHandoverDone => 'The handover is confirmed.';

  @override
  String get loanQrReturnDone =>
      'The return is confirmed; the loan is complete.';

  @override
  String get qrScannerLoanNotHandedOver =>
      'Confirm the handover of the item first.';

  @override
  String get qrScannerLoanAlreadyIssued =>
      'The handover is already confirmed. Use the return code instead.';

  @override
  String get qrScannerLoanReturnMarked =>
      'The owner marked the item as not returned; the dispute decides the outcome.';

  @override
  String get qrScannerLoanActionRequired =>
      'A loan is confirmed by its handover and return actions.';

  @override
  String get timelineLoanHandedOver => 'Item handover confirmed';

  @override
  String get timelineLoanReturned => 'Item return confirmed';

  @override
  String get timelineHandoverConfirmedByReturn =>
      'Handover confirmed by return';

  @override
  String get timelineLoanNotReturned => 'Item marked as not returned';

  @override
  String get reviewSummaryTitle => 'A review of the interaction';

  @override
  String get reviewSummaryHint =>
      'Rate with stars and the ready-made tags; the reviews are revealed mutually.';

  @override
  String get reviewSummaryOrganizerHint =>
      'Participants review the organiser; you answer their reviews.';

  @override
  String get reviewSummaryAction => 'Open the review';

  @override
  String get reviewTitle => 'Review';

  @override
  String get reviewIntro =>
      'Mutual reviews are revealed after both sides write a review or the review window closes.';

  @override
  String get reviewIntroOneWay =>
      'Participants of the event review the organiser; the organiser answers the reviews and writes none.';

  @override
  String get reviewOwnTitle => 'Your review';

  @override
  String get reviewTheirsTitle => 'The review about you';

  @override
  String get reviewTagsNone => 'No tags';

  @override
  String reviewRatingOf(int rating) {
    return '$rating of 5';
  }

  @override
  String get reviewTextLabel => 'Comment (optional)';

  @override
  String get reviewTextHint => 'Optional';

  @override
  String get reviewTagsLabel => 'What stood out?';

  @override
  String get reviewRatingLabel => 'How did it go?';

  @override
  String get reviewRatingRequired => 'Choose a rating from 1 to 5.';

  @override
  String get reviewSubmit => 'Send the review';

  @override
  String get reviewSave => 'Save the changes';

  @override
  String get reviewEdit => 'Edit the review';

  @override
  String get reviewSaved => 'The review is saved.';

  @override
  String get reviewWaiting =>
      'Your review is hidden: waiting for the other side.';

  @override
  String reviewWaitingUntil(String time) {
    return 'The review becomes visible after the other side writes theirs or at $time.';
  }

  @override
  String get reviewRevealed =>
      'The reviews are revealed; yours can no longer be changed.';

  @override
  String get reviewPublishedOwn => 'Your review is published.';

  @override
  String reviewWindowMissed(String time) {
    return 'The review window closed at $time without reviews.';
  }

  @override
  String get reviewUnavailableNotCompleted =>
      'A review can be written after the interaction is completed.';

  @override
  String get reviewUnavailableOrganizer =>
      'You are the organiser: participants review you and you answer their reviews.';

  @override
  String get reviewUnavailable =>
      'A review is unavailable for this interaction.';

  @override
  String get reviewHiddenByModerator =>
      'The review is hidden by a moderator and cannot be changed.';

  @override
  String get reviewRefresh => 'Refresh';

  @override
  String get reviewReplyTitle => 'Answer to the review';

  @override
  String get reviewReplyLabel => 'Answer';

  @override
  String get reviewReplyHint => 'The answer is public and can be sent once.';

  @override
  String get reviewReplyAction => 'Answer';

  @override
  String get reviewReplyRequired => 'Write the answer.';

  @override
  String get reviewReplied => 'The answer is saved.';

  @override
  String reviewReplyBy(String name) {
    return 'Answer: $name';
  }

  @override
  String get reviewTagOther => 'Another tag';

  @override
  String get reviewTagPunctual => 'Punctual';

  @override
  String get reviewTagItemAsDescribed => 'Item as described';

  @override
  String get reviewTagFriendly => 'Friendly';

  @override
  String get reviewTagClearCommunication => 'Clear communication';

  @override
  String get reviewTagFairOffer => 'Fair offer';

  @override
  String get reviewTagItemInOrder => 'Item in order';

  @override
  String get reviewTagReturnedOnTime => 'Returned on time';

  @override
  String get reviewTagClearExplanation => 'Clear explanation';

  @override
  String get reviewTagPatient => 'Patient';

  @override
  String get reviewTagUseful => 'Useful';

  @override
  String get reviewTagHelpedAsPromised => 'Helped as promised';

  @override
  String get reviewTagResponsive => 'Responsive';

  @override
  String get reviewTagInteresting => 'Interesting';

  @override
  String get reviewTagWellOrganized => 'Well organized';

  @override
  String get reviewTagOrganizerPunctual => 'The organiser was punctual';

  @override
  String get reviewTagAsDescribed => 'As described';

  @override
  String get reviewTagTransparentTerms => 'Transparent terms';

  @override
  String get reviewErrorForbidden =>
      'Only a participant of the interaction can write a review.';

  @override
  String get reviewErrorOneWay =>
      'Participants review the organiser; the organiser writes no review.';

  @override
  String get reviewErrorUnavailable =>
      'A review is available only after the interaction is completed.';

  @override
  String get reviewErrorWindowClosed => 'The review window has closed.';

  @override
  String get reviewErrorExists => 'You have already reviewed this interaction.';

  @override
  String get reviewErrorPublished =>
      'A review cannot be changed after the reveal.';

  @override
  String get reviewErrorHidden => 'The review is hidden by a moderator.';

  @override
  String get reviewErrorRating =>
      'A rating is a whole number of stars from 1 to 5.';

  @override
  String get reviewErrorTags => 'These tags do not belong to the scenario.';

  @override
  String get reviewErrorText => 'The review text is too long.';

  @override
  String get reviewErrorReplyExists => 'The review has already been answered.';

  @override
  String get reviewErrorReplyInvalid =>
      'Write the answer within the allowed length.';

  @override
  String get reviewErrorNotFound => 'The review is not available yet.';

  @override
  String get profileReviews => 'Reviews';

  @override
  String get profileReputationAndReviews => 'Reputation and reviews';

  @override
  String get profileOwnLimited =>
      'Your public profile shows only your name, account type, rating and reviews.';

  @override
  String get profileUnsavedChanges => 'Unsaved campus details';

  @override
  String get profileUniversityEmailConfirmed => 'University email confirmed';

  @override
  String get profileReputationTitle => 'Reputation';

  @override
  String get publicProfileTitle => 'Profile';

  @override
  String get publicProfileLimited =>
      'A graduate\'s or former employee\'s profile shows only the rating and reviews.';

  @override
  String get publicProfileRating => 'Rating';

  @override
  String publicProfileRatingValue(String rating, int count) {
    return '$rating of 5 · ratings: $count';
  }

  @override
  String get publicProfileFewReviews => 'Too few reviews yet';

  @override
  String get publicProfileCounters => 'Interactions';

  @override
  String get publicProfileCompleted => 'Completed';

  @override
  String get publicProfileNoShows => 'No-shows';

  @override
  String get publicProfileCancelledAfterAcceptance =>
      'Cancelled after acceptance';

  @override
  String get publicProfileLateCancellations => 'Late cancellations';

  @override
  String get publicProfileTags => 'Mentioned in reviews';

  @override
  String publicProfileTagCount(String tag, int count) {
    return '$tag: $count';
  }

  @override
  String get publicProfileDetails => 'Study and housing';

  @override
  String get publicProfileDetailsHidden =>
      'The dormitory, faculty and year are hidden by privacy settings.';

  @override
  String get publicProfileDetailsEmpty => 'The profile is not filled in yet.';

  @override
  String get publicProfilePreview => 'How others see my profile';

  @override
  String get detailsPolicyTitle => 'Who sees my dormitory, faculty and year';

  @override
  String get detailsPolicyIntro =>
      'This setting applies on all your devices. Your e-mail is never shown on your profile.';

  @override
  String get detailsPolicyStudents => 'All students';

  @override
  String get detailsPolicyStudentsHint =>
      'Students always see them; employees and graduates only after an accepted interaction with you.';

  @override
  String get detailsPolicyRelated => 'Only people I\'ve interacted with';

  @override
  String get detailsPolicyRelatedHint =>
      'Only the other side of an interaction the listing author accepted sees them. Unaccepted responders do not.';

  @override
  String get profileReputationFewRatings => 'Few ratings';

  @override
  String profileReputationRating(num rating) {
    final intl.NumberFormat ratingNumberFormat =
        intl.NumberFormat.decimalPatternDigits(
          locale: localeName,
          decimalDigits: 2,
        );
    final String ratingString = ratingNumberFormat.format(rating);

    return 'Rating $ratingString out of 5';
  }

  @override
  String get profileReputationRatingUnavailable => 'Rating unavailable';

  @override
  String profileReputationCompleted(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Completed interactions: $countString';
  }

  @override
  String profileReputationNoShows(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'No-shows: $countString';
  }

  @override
  String profileReputationCancelled(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Cancelled after acceptance: $countString';
  }

  @override
  String profileReputationLateCancellations(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Late cancellations: $countString';
  }

  @override
  String get profileReputationTags => 'Review tags';

  @override
  String profileReputationTagCount(String tag, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$tag · $countString';
  }

  @override
  String get profileReviewsTitle => 'Reviews about me';

  @override
  String get profileReviewsIntro =>
      'Published reviews about you. Hidden and unrevealed reviews are not shown here.';

  @override
  String get profileReviewsEmpty => 'No published reviews yet.';

  @override
  String get profileReviewsMore => 'Show more';

  @override
  String get settingsPalette => 'Palette';

  @override
  String get paletteLavender => 'Lavender';

  @override
  String get paletteSage => 'Sage';

  @override
  String get paletteSky => 'Sky';

  @override
  String get palettePeach => 'Peach';

  @override
  String get shellHome => 'Home';

  @override
  String get shellTasks => 'My tasks';

  @override
  String get shellCreate => 'Create';

  @override
  String get shellCreateLoading =>
      'Profile is not available yet. Try again after it loads.';

  @override
  String get shellCreateUnavailable =>
      'Creation is available to current students and employees.';

  @override
  String get signInCommunityIntro =>
      'A private community for students and staff at our university';

  @override
  String get signInCodeDelivery => 'Check your inbox';

  @override
  String get signInPasteCode => 'Paste code';

  @override
  String get profileCampusDetails => 'Campus details';

  @override
  String get consentCurrentDocuments => 'Current documents';

  @override
  String get consentHistory => 'Consent history';

  @override
  String get consentHistoryLoading => 'Loading consent history';

  @override
  String get consentHistoryEmpty => 'No consent decisions yet';

  @override
  String get consentHistoryAccepted => 'Accepted';

  @override
  String get consentHistoryRevoked => 'Revoked';

  @override
  String consentDocumentVersion(int version) {
    return 'Version $version';
  }

  @override
  String updateInstalledVersion(String version) {
    return 'Installed version: $version';
  }

  @override
  String get profilePhotoPickerFailed =>
      'Could not open the photo picker. Check permissions and try again.';

  @override
  String get discoveryCampus => 'Whole campus';

  @override
  String get discoveryArea => 'Area';

  @override
  String get discoveryKind => 'Listing type';

  @override
  String get discoveryCategory => 'Category';

  @override
  String get discoveryFilters => 'Filters';

  @override
  String get discoveryApply => 'Apply filters';

  @override
  String get discoveryUnavailableFilter => 'Unavailable option';

  @override
  String get discoveryAreaLimited =>
      'This area shows only university-wide listings for your account.';

  @override
  String get discoveryExplore => 'Explore campus';

  @override
  String get discoveryThingsHint => 'Give, borrow or swap';

  @override
  String get discoverySkillsHint => 'Share what you know';

  @override
  String get discoveryHelpHint => 'Ask or offer help';

  @override
  String get discoveryEventsHint => 'Meetups, games, talks';

  @override
  String get discoveryPurchasesHint => 'Shop together';

  @override
  String get discoveryThings => 'Things';

  @override
  String get discoverySkills => 'Skills';

  @override
  String get discoveryHelp => 'Help';

  @override
  String get discoveryEvents => 'Events';

  @override
  String get discoveryPurchases => 'Group purchases';

  @override
  String get discoveryFeed => 'Latest listings';

  @override
  String get discoveryResults => 'Results';

  @override
  String get discoveryLoading => 'Loading listings';

  @override
  String get discoveryLoadFailed => 'Could not load listings';

  @override
  String discoveryMoreFailed(String reason) {
    return 'Could not load more. $reason';
  }

  @override
  String get discoveryEmptyFeed => 'New listings will appear here.';

  @override
  String get discoveryEmptyResults =>
      'Try a different search or broaden your filters.';

  @override
  String get discoveryEmptyFavorites => 'Save a listing to find it here later.';

  @override
  String get favoritesFilterEmpty => 'No favorites of this type';

  @override
  String get favoritesFilterEmptyDescription =>
      'Switch to All types to manage unavailable listings.';

  @override
  String get collectiveEditorDetails => 'Details';

  @override
  String get listingEditorScopeAndAudience => 'Visibility and audience';

  @override
  String get listingEditorRequired => 'Fill in this field.';

  @override
  String listingEditorDraftRetained(String message) {
    return '$message Your draft is still here.';
  }

  @override
  String get listingEditorVersionChanged =>
      'This listing has changed. Review the current version before saving. Your draft is still here.';

  @override
  String get listingEditorViewVersion => 'View current version';

  @override
  String get listingEditorLoadingVersion => 'Loading current version…';

  @override
  String get listingEditorCurrentVersion => 'Current version';

  @override
  String get listingEditorKeepDraft => 'Continue with my draft';

  @override
  String get listingEditorReviewHint =>
      'If you continue with your draft, the next save will replace the editable fields shown here.';

  @override
  String get eventEditorSchedule => 'Schedule';

  @override
  String get eventEditorVenue => 'Venue';

  @override
  String get eventEditorCapacity => 'Capacity';

  @override
  String eventEditorRegistered(int count) {
    return 'Registered participants: $count';
  }

  @override
  String get eventEditorReadOnly =>
      'The title, description and audience are fixed. Participants are notified if the time or location changes.';

  @override
  String get purchaseEditorTerms => 'Price and quantity';

  @override
  String get purchaseEditorDirectPayment =>
      'Participants pay the organiser directly.';

  @override
  String get publicationEditorScope => 'Role and scope';

  @override
  String get publicationEditorRole =>
      'Headmen can publish and pin notices in their assigned areas.';

  @override
  String get publicationEditorFixedScope =>
      'The publication stays in its original area.';

  @override
  String get publicationEditorPermissionChanged =>
      'You no longer have permission to publish and pin in this area.';

  @override
  String get publicationEditorPin => 'Pinning';

  @override
  String get publicationEditorUnpinned => 'Unpinned';

  @override
  String get complaintAction => 'Report';

  @override
  String get complaintTargetListing => 'Listing';

  @override
  String get complaintTargetMessage => 'Chat message';

  @override
  String get complaintTargetReview => 'Review';

  @override
  String get complaintTargetProfile => 'Profile';

  @override
  String get complaintTargetOther => 'Content';

  @override
  String get complaintReason => 'Reason for reporting';

  @override
  String get complaintNoReasons =>
      'There are no available reasons for reporting.';

  @override
  String complaintRule(String clause) {
    return 'Community rules, section $clause';
  }

  @override
  String get complaintAttachments => 'Attached messages';

  @override
  String get complaintAttachmentsHint =>
      'Select any other loaded messages to include. Moderators can only see the messages attached to this report.';

  @override
  String complaintEvidenceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages attached',
      one: '$count message attached',
    );
    return '$_temp0';
  }

  @override
  String get moderationViewDecision => 'View decision';

  @override
  String get complaintReportedMessage => 'Reported message · always attached';

  @override
  String complaintPhotoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos',
      one: '$count photo',
    );
    return '$_temp0';
  }

  @override
  String get complaintComment => 'Comment (optional)';

  @override
  String get complaintSend => 'Send report';

  @override
  String get complaintSending => 'Sending…';

  @override
  String complaintSent(String status) {
    return 'Report received. $status';
  }

  @override
  String get complaintReasonInvalid =>
      'This reason is no longer available. Choose another reason.';

  @override
  String get complaintOwnContent =>
      'You can only report someone else’s content.';

  @override
  String get complaintMessagesInvalid =>
      'Some attached messages are unavailable or too many were selected. Try attaching fewer messages.';

  @override
  String get complaintCommentInvalid => 'Shorten your comment and try again.';

  @override
  String get complaintConflict =>
      'This request conflicts with a previous report. Check your reports before trying again.';

  @override
  String get complaintsTitle => 'Reports and moderation';

  @override
  String get complaintsFiled => 'My reports';

  @override
  String get complaintsHidden => 'Hidden content';

  @override
  String get complaintsFiledEmpty => 'You haven’t submitted any reports yet.';

  @override
  String get complaintsHiddenEmpty =>
      'You have no content hidden pending review.';

  @override
  String get complaintStatusOpen => 'Under review';

  @override
  String get complaintStatusConfirmed => 'Confirmed';

  @override
  String get complaintStatusRejected => 'Dismissed';

  @override
  String get complaintStatusUnknown => 'Status unavailable';

  @override
  String complaintFiledAt(String date) {
    return 'Reported $date';
  }

  @override
  String complaintReviewedAt(String date) {
    return 'Reviewed $date';
  }

  @override
  String complaintHiddenAt(String date) {
    return 'Hidden $date';
  }

  @override
  String get complaintOpenListing => 'Open listing';

  @override
  String get complaintsPrevious => 'Previous reports';

  @override
  String get complaintsNext => 'Older reports';

  @override
  String get complaintChooseMessages => 'Choose more messages';

  @override
  String get complaintUseMessages => 'Attach selected';

  @override
  String get listingTrustTitle => 'Trust requirements';

  @override
  String get listingTrustMinimum => 'Minimum completed interactions';

  @override
  String listingTrustMinimumValue(int count) {
    return 'At least $count completed interactions';
  }

  @override
  String get listingTrustNoShows => 'No uncontested no-shows';

  @override
  String get listingTrustFewReviews => 'Too few reviews';

  @override
  String listingTrustRating(double rating) {
    final intl.NumberFormat ratingNumberFormat =
        intl.NumberFormat.decimalPatternDigits(
          locale: localeName,
          decimalDigits: 1,
        );
    final String ratingString = ratingNumberFormat.format(rating);

    return 'Rating: $ratingString';
  }

  @override
  String listingTrustCompleted(int count) {
    return 'Completed interactions: $count';
  }

  @override
  String listingTrustNoShowCount(int count) {
    return 'Uncontested no-shows: $count';
  }

  @override
  String get listingTrustDoesNotMeet => 'Does not meet trust requirements';

  @override
  String get listingTrustRejected =>
      'You do not meet this listing’s trust requirements.';

  @override
  String get affiliationConfirmed => 'Verified';

  @override
  String get affiliationUnconfirmed => 'Unverified';

  @override
  String get affiliationExpired => 'Verification expired';

  @override
  String get affiliationRevoked => 'Verification revoked';

  @override
  String get affiliationNoArea => 'Area not selected';

  @override
  String get affiliationChooseArea =>
      'Select your area in your profile to verify it.';

  @override
  String get affiliationMethods =>
      'Verification is automatic if your university email is on the official list. Otherwise, show your document and code to the headman. If your area has no headman, bring your document to a campus administrator.';

  @override
  String get affiliationAppealHint => 'You can appeal this decision.';

  @override
  String get affiliationShowCode => 'Show code to headman';

  @override
  String get affiliationRenewalCode => 'Show renewal code';

  @override
  String get affiliationCodeInstructions =>
      'Show this code and your document to the headman. The code refreshes automatically.';

  @override
  String get affiliationCodeExpired =>
      'The code has expired. Ask the holder to show a new code and scan it again.';

  @override
  String get affiliationCodeUsed => 'This code has already been used.';

  @override
  String get affiliationInvalidCode => 'Scan a valid area verification code.';

  @override
  String get affiliationWrongArea =>
      'Only the headman of this area can perform this action.';

  @override
  String get affiliationClaimChanged =>
      'The holder’s claimed area has changed. Ask for a new code.';

  @override
  String get affiliationStateChanged =>
      'Verification is unavailable for the current status. Check the profile for updates.';

  @override
  String get affiliationFeedLocked =>
      'Verify your affiliation to see this area’s feed.';

  @override
  String get affiliationHowToVerify => 'How to verify';

  @override
  String get affiliationScan => 'Scan verification code';

  @override
  String get affiliationScanInstructions =>
      'Point the camera at the area verification code.';

  @override
  String get affiliationCheckDocument =>
      'Check the holder’s dormitory pass or student ID before confirming.';

  @override
  String get affiliationConfirm => 'I confirm';

  @override
  String get affiliationScanAgain => 'Scan another code';

  @override
  String get affiliationManagedClaims => 'Verified in your areas';

  @override
  String get affiliationRevoke => 'Revoke verification';

  @override
  String get affiliationReason => 'Reason for revocation';

  @override
  String get affiliationReasonRequired => 'Enter a reason for revocation.';

  @override
  String get affiliationCancel => 'Cancel';

  @override
  String get affiliationRoster => 'Verified members';

  @override
  String get affiliationRosterEmpty =>
      'There are no verified members in this area.';

  @override
  String get confirmationCodeShow => 'Show six-digit code';

  @override
  String get confirmationCodeEnter => 'Enter code';

  @override
  String get confirmationCodeShowHint =>
      'Show the code to the other participant so they can confirm this step.';

  @override
  String get confirmationCodeEnterHint =>
      'The other participant will show it to you.';

  @override
  String get confirmationCodeField => 'Meeting code';

  @override
  String get confirmationCodeCheck => 'Check code';

  @override
  String confirmationCodeCountdown(String time) {
    return 'Code expires in $time';
  }

  @override
  String get confirmationCodeEnded =>
      'This code has expired. Get a new one to show the other participant.';

  @override
  String get confirmationCodeRenew => 'Get a new code';

  @override
  String get confirmationCodeInvalid =>
      'Check the code and enter the current code for this step.';

  @override
  String get confirmationCodeExpired =>
      'This code has expired. Ask the other participant for a new one.';

  @override
  String get confirmationCodeEnterNew => 'Enter a new code';

  @override
  String get confirmationCodeAttemptsExceeded =>
      'No attempts left for this interaction.';

  @override
  String get confirmationCodeOwn => 'Enter the other participant’s code.';

  @override
  String get confirmationCodeUnavailable =>
      'A six-digit code is unavailable for this interaction.';

  @override
  String get confirmationCodeHandover => 'Item handover';

  @override
  String get confirmationCodeReturn => 'Item return';

  @override
  String get confirmationCodePrompt => 'Enter the six-digit code';

  @override
  String get confirmationCodeScan => 'Scan with camera';

  @override
  String get reviewComposeTitle => 'Leave a review';

  @override
  String get reviewPublishedLabel => 'Published';

  @override
  String get reviewSending => 'Sending…';

  @override
  String get reviewEventPublication =>
      'Participants review the organiser. Event reviews are published immediately.';

  @override
  String get profileParticipantReviewsTitle => 'Member reviews';

  @override
  String get profileReviewsPublishedTitle => 'Interaction reviews';

  @override
  String get profileReviewsPublishedSubtitle => 'Published reviews and replies';

  @override
  String get profileReputationTrustTitle => 'Trust in the community';

  @override
  String get profileReputationTrustBody =>
      'Reviews help you understand how interactions go in Campus.';

  @override
  String get profileReputationHow => 'How ratings work';

  @override
  String get profileReputationPublishedTitle => 'Completed interactions';

  @override
  String get profileReputationPublishedBody =>
      'Published ratings from completed interactions count toward the rating. A monthly limit applies to ratings between each pair of people.';

  @override
  String get profileReputationMeetingTitle => 'Confirmed meeting';

  @override
  String get profileReputationMeetingBody =>
      'The way the interaction was confirmed affects the weight of its rating.';

  @override
  String get profileReputationRemoteTitle =>
      'Interaction without an in-person meeting';

  @override
  String get profileReputationRemoteBody =>
      'Some interactions without an in-person meeting can also count if their completion is confirmed.';

  @override
  String get profileReputationEligibilityBody =>
      'A rating appears once there are enough eligible ratings. Their number can differ from the number of published reviews.';

  @override
  String profileReputationRatingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count eligible ratings',
      one: '$count eligible rating',
    );
    return '$_temp0';
  }

  @override
  String get reviewExchangeScenario => 'Item exchange';

  @override
  String get reviewLoanScenario => 'Item loan';

  @override
  String get reviewGiveawayScenario => 'Item giveaway';

  @override
  String get reviewTextPlaceholder => 'Tell us how it went';

  @override
  String get disputeTitle => 'Dispute';

  @override
  String get disputeOpen => 'Open a dispute';

  @override
  String get disputeView => 'View dispute';

  @override
  String get disputeReason => 'What happened';

  @override
  String get disputeReasonHint =>
      'Describe what happened and why you dispute the mark.';

  @override
  String get disputeReasonRequired => 'Describe why you are opening a dispute.';

  @override
  String get disputeReasonInvalid =>
      'Enter a reason within the allowed length.';

  @override
  String get disputeSubmit => 'Submit dispute';

  @override
  String get disputeUnderReview => 'Under review';

  @override
  String get disputeUnderReviewDetail =>
      'Moderators are reviewing the case and will make a decision.';

  @override
  String get disputeDecided => 'Decision made';

  @override
  String get disputeDecidedDetail =>
      'The decision and its reason are shown below.';

  @override
  String get disputeDecisionTitle => 'Dispute decision';

  @override
  String get disputeDecisionOutcome => 'Outcome';

  @override
  String get disputeDecisionPending => 'Pending';

  @override
  String get disputeTimeline => 'Timeline';

  @override
  String get disputeEarlierEvents => 'Earlier events';

  @override
  String get disputeOpened => 'Dispute opened';

  @override
  String get disputeNoShow => 'No-show';

  @override
  String get disputeNoShowUnderReview => 'No-show under dispute';

  @override
  String get disputeNotReturned => 'Item not returned';

  @override
  String get disputeInteractionNotHeld => 'Interaction did not take place';

  @override
  String get disputeWrongSubject =>
      'This dispute type no longer matches the mark. Open the current event.';

  @override
  String get disputeRequestChanged =>
      'The server already received a request with different details. Reopen the event.';

  @override
  String get disputePayment => 'Share payment mark';

  @override
  String get disputeOpenPayment => 'Dispute the payment mark';

  @override
  String get disputeDecisionKeep => 'Mark upheld';

  @override
  String get disputeDecisionLift => 'No-show removed';

  @override
  String get disputeDecisionConfirmPayment => 'Payment confirmed';

  @override
  String get disputeDecisionRejectPayment => 'Payment mark rejected';

  @override
  String get disputeForbidden => 'You do not have access to this dispute.';

  @override
  String get disputeUnavailable =>
      'You cannot open a dispute about this event now.';

  @override
  String get disputeWindowClosed => 'The dispute window has closed.';

  @override
  String get disputeTooEarly => 'The dispute window has not opened yet.';

  @override
  String disputeAvailableAt(String time) {
    return 'You can open a dispute from $time.';
  }

  @override
  String get disputeListingUnavailable =>
      'The listing is unavailable. Times are shown in UTC.';

  @override
  String get disputeAttachments => 'Photo attachments';

  @override
  String get disputeAttachmentsWait =>
      'Wait for photos to finish uploading, or remove failed photos.';

  @override
  String get disputeAttachmentsInvalid =>
      'Remove any unavailable photos and upload them again before submitting.';

  @override
  String get disputeAttachmentUnavailable => 'This photo is unavailable.';

  @override
  String get purchasePaymentToOrganiser => 'Payment to the organiser';

  @override
  String get purchaseVerifyReceipt =>
      'Confirm receipt of payment for this share.';

  @override
  String get purchaseOpenPickup => 'Open pickup';

  @override
  String get purchaseOwnShareHeading => 'My share';

  @override
  String get purchaseIssuedHistory =>
      'The record is available in your activity history.';

  @override
  String get purchaseWaitForOrganiser =>
      'Wait for confirmation from the organiser.';

  @override
  String get purchasePickupAfterPayment => 'Open the pickup details.';

  @override
  String get purchaseVerifyHeading => 'What to check';

  @override
  String purchasePaymentUnits(int units) {
    String _temp0 = intl.Intl.pluralLogic(
      units,
      locale: localeName,
      other: '$units shares',
      one: '1 share',
    );
    return '$_temp0';
  }

  @override
  String get purchasePaymentTitle => 'Payment and pickup';

  @override
  String get purchasePaymentDirect =>
      'Arrange payment directly with the organiser.';

  @override
  String get purchasePaymentUnmarked => 'Payment has not been marked';

  @override
  String get purchasePaymentWaiting => 'The organiser is checking your payment';

  @override
  String get purchasePaymentMarked => 'Participant marked payment';

  @override
  String get purchasePaymentApproved => 'Payment confirmed';

  @override
  String get purchasePaymentDeclined =>
      'Payment rejected. You can mark it again.';

  @override
  String get purchasePaymentDeclinedOwner => 'Payment rejected';

  @override
  String get purchasePaymentDisputed => 'Payment under dispute';

  @override
  String get purchaseMarkPaid => 'Mark as paid';

  @override
  String get purchaseConfirmPaid => 'Confirm payment';

  @override
  String get purchaseRejectPaid => 'Reject payment';

  @override
  String get purchaseDisputeAvailable => 'You can open a payment dispute';

  @override
  String get purchaseShareIssued => 'Share handed over';

  @override
  String get purchaseQrHint =>
      'Either person can show the code. Whoever has a connection scans it.';

  @override
  String get purchasePickupTitle => 'Pickup';

  @override
  String get purchasePickupPlace => 'Pickup location';

  @override
  String get purchaseStartPayment => 'Start payment';

  @override
  String get purchaseReschedulePickup => 'Reschedule pickup';

  @override
  String get purchaseRescheduleHint =>
      'Participants will be notified about the change.';

  @override
  String get purchaseActualPrice => 'Actual unit price';

  @override
  String get purchaseChangePrice => 'Change price';

  @override
  String get purchasePriceReason => 'Reason for the price change';

  @override
  String get purchasePriceReasonInvalid =>
      'Enter a reason within the allowed length.';

  @override
  String purchasePriceChangedReason(String reason) {
    return 'Price changed: $reason';
  }

  @override
  String purchaseWithdrawalRemaining(int hours, int minutes) {
    return 'Time left to leave without penalty: $hours h $minutes min';
  }

  @override
  String get purchaseWithdrawalClosed =>
      'The window to leave without penalty has closed.';

  @override
  String get purchaseLeaveWithoutPenalty => 'Leave without penalty';

  @override
  String get purchaseWithdrawalPaymentPending =>
      'A share with a recorded payment cannot be withdrawn.';

  @override
  String get purchaseRefundWarning =>
      'Refund all recorded payments before cancelling the purchase.';

  @override
  String get purchaseRefundConfirmed => 'I have refunded all recorded payments';

  @override
  String get purchaseRefreshData => 'Refresh data';

  @override
  String get purchaseRefreshPayment => 'Refresh payment status';

  @override
  String get purchasePaymentChanged =>
      'Payment status changed. Refresh it before trying again.';

  @override
  String get purchaseStalePayment =>
      'The displayed payment status may be out of date.';

  @override
  String get accountAccessCheckTitle => 'Verify account access';

  @override
  String get accountAccessCheckBody =>
      'Check with the server to continue using your account.';

  @override
  String get accountBlockTitle => 'Account blocked';

  @override
  String get accountBlockSignInBody =>
      'Sign in again to check the block or to appeal, export your data, or delete your account.';

  @override
  String get accountBlockSignInAction => 'Sign in again';

  @override
  String get accountBlockBody =>
      'Access returns after the server confirms the block has ended.';

  @override
  String get accountBlockReason => 'Reason';

  @override
  String get accountBlockReasonUnavailable =>
      'The server did not provide a reason.';

  @override
  String get accountBlockEnd => 'Scheduled end';

  @override
  String get accountBlockIndefinite => 'No scheduled end';

  @override
  String get accountBlockCheck => 'Check status';

  @override
  String accountBlockCheckFailed(String message) {
    return 'Could not check account status. $message';
  }

  @override
  String get appealsTitle => 'Appeals';

  @override
  String get appealsEmpty => 'There are no decisions to appeal here.';

  @override
  String get appealTitle => 'Appeal';

  @override
  String get appealOriginalDecision => 'Original decision';

  @override
  String get appealOriginalReason => 'Reason for the original decision';

  @override
  String get appealContentHide => 'Content hidden';

  @override
  String appealHiddenTarget(String target) {
    return 'Hidden content: $target';
  }

  @override
  String get appealAffiliationRevocation => 'Affiliation revoked';

  @override
  String get appealReasonUnavailable => 'Reason unavailable';

  @override
  String get appealOpenDecision => 'Appeal the block';

  @override
  String get appealYourReason => 'Your reasons for appealing';

  @override
  String get appealReasonRequired => 'Explain why you are appealing.';

  @override
  String get appealOnce =>
      'Each decision can be appealed once. The reviewer’s decision is final.';

  @override
  String get appealSubmit => 'File appeal';

  @override
  String get appealUnavailable =>
      'This decision or appeal is unavailable to you.';

  @override
  String get appealAlreadyFiled =>
      'An appeal has already been filed for this decision.';

  @override
  String get appealView => 'View appeal';

  @override
  String get appealPending => 'Under review';

  @override
  String get appealUpheld => 'Appeal upheld';

  @override
  String get appealDismissed => 'Appeal dismissed';

  @override
  String get appealFinalReason => 'Reason for the final decision';

  @override
  String appealFiledAt(String time) {
    return 'Filed $time';
  }

  @override
  String appealDecidedAt(String time) {
    return 'Decided $time';
  }

  @override
  String appealDeadline(String time) {
    return 'Target review date: $time';
  }

  @override
  String appealOverdue(String time) {
    return 'Review overdue since $time';
  }

  @override
  String get eventSeatsReserved =>
      'The available seats are held for the queue.';

  @override
  String get eventQueueOffer => 'Confirm the offer to register for the event.';

  @override
  String get purchaseQueueFixed =>
      'The composition is fixed. The queue can receive units that become available.';

  @override
  String purchaseQueueRequested(int units) {
    return 'Requested units: $units';
  }

  @override
  String purchaseQueueOffer(int offered, int requested) {
    return 'Offered units: $offered of $requested requested';
  }

  @override
  String get dataExportTitle => 'Export my data';

  @override
  String get dataExportDescription =>
      'Request a JSON archive of your Campus data. We’ll email you when it’s ready.';

  @override
  String get dataExportRequest => 'Request export';

  @override
  String get dataExportRefresh => 'Refresh status';

  @override
  String get dataExportEmpty => 'You have no export requests yet.';

  @override
  String get dataExportPending => 'Preparing your archive';

  @override
  String get dataExportReady => 'Ready to download';

  @override
  String get dataExportFailed =>
      'Export failed. You can request a new archive.';

  @override
  String get dataExportExpired => 'Archive expired';

  @override
  String get dataExportUnknown => 'Status unavailable';

  @override
  String dataExportAvailableUntil(String date) {
    return 'Available until $date';
  }

  @override
  String get dataExportDownload => 'Download JSON';

  @override
  String get dataExportDownloadFailed =>
      'Could not open the download link. Try again.';

  @override
  String get dataExportLoadMore => 'Show earlier exports';

  @override
  String get skillTags => 'Tags';

  @override
  String get skillAddTag => 'Add a tag';

  @override
  String get skillPreferredFormat => 'Preferred format';

  @override
  String get skillPreferredFormatHint =>
      'You can choose the format of each lesson separately.';

  @override
  String get skillFormatInPerson => 'In person';

  @override
  String get skillFormatAny => 'Any format';

  @override
  String get helpLocation => 'Location';

  @override
  String get helpEditorLocation => 'Suggested location (optional)';

  @override
  String get serviceListingSaved => 'Changes saved';

  @override
  String get serviceListingSave => 'Save changes';

  @override
  String get serviceDraftDiscardBody => 'Remove this draft from this device?';

  @override
  String get serviceDraftOnDevice =>
      'Draft saved on this device. Reopen the same editor from Create.';

  @override
  String get serviceDraftOffline =>
      'You can save the draft on this device. Publishing requires a connection.';

  @override
  String get serviceEditOffline => 'Connect to save changes.';

  @override
  String get serviceDraftRetryPending =>
      'Campus has not confirmed the publication. Retry when connected.';

  @override
  String get serviceDraftRetryExpired =>
      'The publication could not be confirmed in time. Check My listings.';

  @override
  String get listingLocalDraftSaved => 'Draft saved on this device.';

  @override
  String get listingLocalDraftSaveFailed =>
      'Could not save the draft on this device.';

  @override
  String get listingLocalDraftDeleteFailed =>
      'Published. The local draft could not be removed.';

  @override
  String get listingLocalPhotoRetry =>
      'Upload this photo again before publishing.';

  @override
  String get listingLocalEventPhotos => 'Event photos';

  @override
  String get purchaseUnitLabel => 'Share unit';

  @override
  String get purchaseUnitHint => 'For example, 1 pack';

  @override
  String purchaseUnitValue(String unit) {
    return 'One share unit: $unit';
  }

  @override
  String get annualStatusTitle => 'Confirm status';

  @override
  String annualStatusDeadline(String date) {
    return 'Confirm your university email by $date to keep your current access.';
  }

  @override
  String get annualStatusExplanation =>
      'Verify a university email to confirm your status. If you miss the deadline, you can finish existing interactions and view your history. Creating listings and responding to new ones requires active status.';

  @override
  String get annualStatusChooseAddress =>
      'Choose a university email to receive your code.';

  @override
  String get annualStatusNoAddresses =>
      'Add a university email in your account settings to confirm your status.';

  @override
  String get annualStatusConfirmed => 'Your status is confirmed.';

  @override
  String get annualStatusRestricted =>
      'Your university status has expired. You can finish existing interactions and view your history. Confirm your status to create listings and respond to new ones.';

  @override
  String get assistantCopyCode => 'Copy code';

  @override
  String get assistantGalleryBefore => 'Before';

  @override
  String get assistantGalleryAfter => 'After';

  @override
  String get assistantGalleryUnavailable =>
      'Photos unavailable or changed. Ask for a new gallery preview.';

  @override
  String get assistantGalleryChoose => 'Choose photos';

  @override
  String get assistantGalleryApply => 'Apply gallery changes';

  @override
  String get assistantGalleryEmpty => 'No attached photos';

  @override
  String get assistantGalleryCover => 'Cover';

  @override
  String get assistantGallerySelectionHelp =>
      'Choose a cover, reorder, or detach photos. Nothing changes until you confirm.';

  @override
  String get assistantGallerySetCover => 'Set as cover';

  @override
  String get assistantGalleryMoveUp => 'Move up';

  @override
  String get assistantGalleryMoveDown => 'Move down';

  @override
  String get assistantGalleryDetach => 'Detach from listing';

  @override
  String get assistantGalleryReset => 'Reset choices';

  @override
  String get assistantGalleryReview => 'Review gallery changes';

  @override
  String get assistantShareReview =>
      'Review the shared text before adding it to the draft.';

  @override
  String get assistantShareTooLong =>
      'The two texts won’t fit together. Shorten the current draft first.';

  @override
  String get assistantShareAdd => 'Add to draft';

  @override
  String get assistantShareKeep => 'Keep draft as is';

  @override
  String get assistantSharePhotoReview =>
      'Review shared photo before adding it to this draft.';

  @override
  String get assistantSharePhotoName => 'Shared photo';

  @override
  String get assistantShareNoPhotoSlot =>
      'There is no room for this photo in the draft.';

  @override
  String get assistantSharePhotoBusy =>
      'Could not read the shared photo. You can choose it again using Attach photo.';

  @override
  String get assistantShareDocumentUnavailable =>
      'Could not read the shared document. You can choose it again using Choose a document.';

  @override
  String get assistantPinLimit =>
      'Unpin a message in this conversation before pinning another one.';

  @override
  String get assistantPinnedMessages => 'Pinned messages';

  @override
  String get assistantPinMessage => 'Pin message';

  @override
  String get assistantUnpinMessage => 'Unpin message';

  @override
  String get assistantPinsLatest => 'Back to latest messages';

  @override
  String get assistantPinnedPhoto => 'Photo message';

  @override
  String get assistantPinnedReply => 'Assistant reply';

  @override
  String get assistantTitle => 'Assistant';

  @override
  String get assistantOpen => 'Open assistant';

  @override
  String get assistantPhotoEdit => 'Edit photo';

  @override
  String get assistantPhotoEditFailed =>
      'Could not edit this photo. Try a smaller JPG, PNG or WebP.';

  @override
  String get assistantPhotoEditDrag => 'Drag over the area to crop or hide.';

  @override
  String get assistantPhotoEditCrop => 'Crop';

  @override
  String get assistantPhotoEditRotate => 'Rotate right';

  @override
  String get assistantPhotoEditMask => 'Hide details';

  @override
  String get assistantPhotoEditUndo => 'Undo';

  @override
  String get assistantPhotoEditApply => 'Apply selection';

  @override
  String get assistantPhotoEditClearSelection => 'Clear selection';

  @override
  String get assistantPhotoEditUse => 'Use edited photo';

  @override
  String get assistantPhotoAttach => 'Attach photo';

  @override
  String get assistantPhoto => 'Attached photo';

  @override
  String get assistantPhotoUploading => 'Uploading photos';

  @override
  String get assistantPhotoRejected =>
      'Photo rejected. Remove the marked file and choose another photo.';

  @override
  String get assistantPhotoFailed =>
      'Could not upload the photos. Try sending again or remove the file.';

  @override
  String get assistantPhotoAttaching => 'Attaching the photo…';

  @override
  String get assistantPhotoCreatePrivateDraft => 'Create private draft';

  @override
  String get assistantPhotoOpenPrivateDraft => 'Open private draft';

  @override
  String get assistantPhotoDraftUnavailable =>
      'This private draft is no longer available.';

  @override
  String get assistantPhotoCheckStatus => 'Check status';

  @override
  String get assistantPrompt => 'Message the assistant';

  @override
  String get assistantDictationStart => 'Dictate on device';

  @override
  String get assistantDictationStop => 'Stop dictation';

  @override
  String get assistantDictationProcessing => 'Processing dictation';

  @override
  String get assistantDictationUnavailable =>
      'On-device dictation is unavailable. You can still type.';

  @override
  String get assistantDictationPermission =>
      'Allow microphone access in Android settings to dictate, or type your message.';

  @override
  String get assistantDictationNoSpeech =>
      'No speech was recognized. Try again or type your message.';

  @override
  String get assistantDictationTooLong =>
      'The dictation would exceed the message length limit. Try a shorter phrase.';

  @override
  String get assistantReferenceStarter => 'Ask the official reference';

  @override
  String get assistantReferencePrompt => 'Campus reference: ';

  @override
  String get assistantAskAboutCard => 'Ask the assistant';

  @override
  String get assistantContextLoading => 'Loading attached card…';

  @override
  String get assistantContextUnavailable =>
      'Attached card unavailable. Remove it to send.';

  @override
  String get assistantContextRemove => 'Remove attached card';

  @override
  String get assistantQuotePick => 'Quote from this reply';

  @override
  String get assistantQuoteHelp =>
      'Select up to 400 characters from one fragment. Attaching only adds it to your draft.';

  @override
  String get assistantQuoteAttach => 'Attach quote';

  @override
  String get assistantQuoteRemove => 'Remove quote';

  @override
  String get assistantQuoteUnavailable =>
      'This reply has no available quote fragments.';

  @override
  String get assistantDocumentChoose => 'Choose a document';

  @override
  String get assistantDocumentTypes => 'Documents (PDF, DOCX, TXT)';

  @override
  String get assistantDocumentTooLarge =>
      'The document is too large to preview.';

  @override
  String get assistantDocumentNoText =>
      'No readable text. Some scanned PDFs have no text layer.';

  @override
  String get assistantDocumentUploadDisclosure =>
      'Your selected file goes to the Campus server to extract its text. Campus does not save the original or send it to the AI model. The AI model receives only the text you select, after you tap Send.';

  @override
  String get assistantDocumentPrivacy =>
      'The file is only used for this preview. Only the text you select is shared when you send; it may appear in the answer.';

  @override
  String assistantDocumentPage(int number) {
    return 'Page $number';
  }

  @override
  String get assistantDocumentSelectPage => 'Include this page';

  @override
  String get assistantDocumentPreview => 'Document text preview';

  @override
  String get assistantDocumentUseSelection => 'Use highlighted text';

  @override
  String get assistantDocumentUsePreview => 'Use this whole text';

  @override
  String get assistantDocumentSelected => 'Text that will be attached';

  @override
  String get assistantDocumentExcerptTooLong =>
      'The selection is too long. Choose a smaller excerpt.';

  @override
  String get assistantDocumentAttachSelection => 'Attach selected text';

  @override
  String get assistantDocumentRemove => 'Remove document excerpt';

  @override
  String get assistantEmpty => 'Ask the assistant a question to start.';

  @override
  String get assistantStarterEvents => 'What\'s happening on campus today?';

  @override
  String get assistantStarterBookings => 'Show my bookings';

  @override
  String get assistantStarterRoom => 'Find a free study room';

  @override
  String get assistantSend => 'Send message';

  @override
  String get assistantStop => 'Stop response';

  @override
  String get assistantResponseStopped =>
      'Response stopped. This partial answer is only shown here.';

  @override
  String get assistantEditAndRetry => 'Edit and retry';

  @override
  String get assistantSpeechPlay => 'Read answer aloud';

  @override
  String get assistantSpeechPause => 'Pause reading';

  @override
  String get assistantSpeechResume => 'Resume reading';

  @override
  String get assistantSpeechStop => 'Stop reading';

  @override
  String get assistantSpeechUnavailable =>
      'An installed voice for this language is not available. You can still read the answer on screen.';

  @override
  String get assistantSpeechTooLong => 'This answer is too long to read aloud.';

  @override
  String get assistantSpeechFormula => 'Formula shown on screen.';

  @override
  String get assistantSpeechCode => 'Code shown on screen.';

  @override
  String assistantSpeechFraction(String numerator, String denominator) {
    return '$numerator over $denominator';
  }

  @override
  String assistantSpeechSquareRoot(String radicand) {
    return 'square root of $radicand';
  }

  @override
  String get assistantSpeechPlus => 'plus';

  @override
  String get assistantSpeechMinus => 'minus';

  @override
  String get assistantSpeechEquals => 'equals';

  @override
  String get assistantSpeechDivide => 'divided by';

  @override
  String get assistantSpeechMultiply => 'times';

  @override
  String get assistantSpeechPower => 'to the power of';

  @override
  String get assistantExportAnswer => 'Export answer';

  @override
  String get assistantExportScope =>
      'Only this answer or the selected table. Link addresses, attachments and action cards are not included.';

  @override
  String get assistantExportPdf => 'Save as PDF';

  @override
  String get assistantExportFormulaHint =>
      'Formulas are kept as readable TeX source.';

  @override
  String get assistantExportMarkdown => 'Save as Markdown';

  @override
  String assistantExportTable(int number) {
    return 'Save table $number as CSV';
  }

  @override
  String get assistantExportFailed => 'Could not save the file. Try again.';

  @override
  String get assistantExportTooLarge =>
      'This answer is too long to export as a file.';

  @override
  String get assistantExportClose => 'Close';

  @override
  String get assistantExportRemovedLink => '[link omitted]';

  @override
  String get assistantBookmarks => 'Saved';

  @override
  String get assistantBookmarksEmpty => 'No bookmarked messages';

  @override
  String get assistantBookmarkSave => 'Bookmark message';

  @override
  String get assistantBookmarkSavePrompt => 'Bookmark your prompt';

  @override
  String get assistantBookmarkSaveAnswer => 'Bookmark this reply';

  @override
  String get assistantBookmarkPrompt => 'Prompt';

  @override
  String get assistantBookmarkAnswer => 'Assistant reply';

  @override
  String get assistantBookmarkLabel => 'Bookmark name (optional)';

  @override
  String get assistantBookmarkRename => 'Rename bookmark';

  @override
  String get assistantBookmarkRemove => 'Remove bookmark';

  @override
  String get assistantBookmarkSaved => 'Message saved';

  @override
  String get assistantBookmarksEarlier => 'Earlier bookmarks';

  @override
  String get assistantBranch => 'Branch from this message';

  @override
  String get assistantBranchHelp =>
      'The new private chat copies available text up to this message, without photos or actions. Nothing is sent to the AI.';

  @override
  String get assistantBranchTitle => 'New chat name (optional)';

  @override
  String get assistantBranchCreate => 'Create branch';

  @override
  String get assistantSavedPhotos => 'Photos in this conversation';

  @override
  String get assistantAttachmentsEmpty =>
      'There are no saved photos in this conversation.';

  @override
  String get assistantAttachmentReuse => 'Attach to draft';

  @override
  String get assistantAttachmentUnavailable =>
      'A saved photo is no longer available. Remove it and try again.';

  @override
  String get assistantBookmarkLatest => 'Show latest messages';

  @override
  String get assistantBookmarkUnavailable =>
      'This saved message is no longer available.';

  @override
  String get assistantEarlier => 'Earlier messages';

  @override
  String get assistantClear => 'Clear history';

  @override
  String get assistantClearPrompt =>
      'Permanently delete this conversation on all your devices?';

  @override
  String get assistantYou => 'You';

  @override
  String get assistantResponding => 'Assistant is responding';

  @override
  String get assistantUnavailable =>
      'The assistant is temporarily unavailable. Try again later.';

  @override
  String get assistantQuota =>
      'Your AI quota is exhausted. Try again when it resets.';

  @override
  String get assistantConsentRequired =>
      'To use the assistant, allow your requests to be sent to the AI provider.';

  @override
  String get assistantReviewConsent => 'Review consent';

  @override
  String get assistantProviderConsent => 'AI provider data transfer';

  @override
  String get assistantConsentConfirm => 'Allow transfer to the AI provider';

  @override
  String get assistantBusy =>
      'The assistant is already replying. Try again shortly.';

  @override
  String get assistantCleared => 'The history was cleared on another device.';

  @override
  String get assistantCrossBorderConfirm => 'Allow cross-border data transfer';

  @override
  String get assistantConversations => 'Assistant conversations';

  @override
  String get assistantConversationNew => 'New chat';

  @override
  String get assistantConversationSearch => 'Search conversations';

  @override
  String get assistantConversationEmpty => 'No conversations found';

  @override
  String get assistantConversationDefault => 'Main conversation';

  @override
  String get assistantConversationUntitled => 'Untitled conversation';

  @override
  String get assistantConversationRename => 'Rename conversation';

  @override
  String get assistantConversationDelete => 'Delete conversation';

  @override
  String get assistantConversationDeleteConfirm =>
      'Delete this conversation and its messages? This cannot be undone.';

  @override
  String get assistantConversationName => 'Conversation name';

  @override
  String get assistantConversationSave => 'Save name';

  @override
  String get assistantConversationMore => 'Load more conversations';

  @override
  String get assistantConversationDiscardTitle => 'Discard draft?';

  @override
  String get assistantConversationDiscardPrompt =>
      'Unsent text and attachments in this chat will be discarded.';

  @override
  String get assistantConversationDiscard => 'Discard draft';

  @override
  String get assistantTemporaryTitle => 'Temporary chat';

  @override
  String get assistantTemporaryEnd => 'End temporary chat';

  @override
  String get assistantTemporaryRetryWarning =>
      'Sending again starts a new request and may use your quota again.';

  @override
  String get assistantTemporaryNotice =>
      'Text only, without Campus lookups, actions or attachments. This chat is not added to your history and is cleared when you leave the screen or background the app. The AI provider processes the text and may retain it under its policy. Campus keeps usage and short-lived retry data.';

  @override
  String assistantReadCall(String name) {
    return 'Read function: $name';
  }

  @override
  String get assistantListing => 'Open listing';

  @override
  String get assistantListingEditBefore => 'Before';

  @override
  String get assistantListingEditAfter => 'After';

  @override
  String get assistantListingEditTitle => 'Title';

  @override
  String get assistantListingEditDescription => 'Description';

  @override
  String get assistantListingEditApply => 'Apply edit';

  @override
  String get assistantActionConfirm => 'Confirm';

  @override
  String get assistantPublishListing => 'Publish';

  @override
  String get assistantOpenListing => 'Open listing';

  @override
  String assistantMeetingGroupSize(int size) {
    return 'Group size: $size';
  }

  @override
  String assistantMeetingEnds(String end, String zone) {
    return 'Ends: $end ($zone)';
  }

  @override
  String get assistantMeetingInvitation => 'Meeting invitation';

  @override
  String get assistantMeetingInvitationDraft => 'Invitation draft';

  @override
  String get assistantMeetingInvitationCopy => 'Copy invitation';

  @override
  String get assistantMeetingInvitationCopied => 'Invitation copied';

  @override
  String get assistantMeetingInvitationCopyFailed =>
      'Could not copy the invitation';

  @override
  String assistantMeetingInvitationText(
    String room,
    String start,
    String end,
    String url,
  ) {
    return 'Join our meeting at $room.\nFrom $start to $end.\nRoom schedule (Campus members only): $url';
  }

  @override
  String get assistantActionEdit => 'Edit';

  @override
  String get assistantActionSendDraft => 'Send draft';

  @override
  String get assistantActionOpenChat => 'Open chat';

  @override
  String get assistantActionOpenScreen => 'Open in Campus';

  @override
  String get assistantActionConfirmed => 'Confirmed';

  @override
  String get assistantActionExecuted => 'Completed';

  @override
  String get assistantActionFailed => 'Could not complete this action';

  @override
  String get assistantActionRejected => 'Cancelled';

  @override
  String get assistantActionExpired => 'Proposal expired';

  @override
  String get assistantActionJoinQueue => 'Join the waitlist if full';

  @override
  String get assistantActionSkipQueue => 'Skip the waitlist if full';

  @override
  String assistantActionUnits(int units) {
    return 'Units: $units';
  }

  @override
  String assistantActionStart(String time, String zone) {
    return 'Starts: $time ($zone)';
  }

  @override
  String assistantActionInteraction(String id) {
    return 'Participation: $id';
  }

  @override
  String assistantActionChange(String action, String target) {
    return 'Revise the proposal “$action” for $target. Changes: ';
  }

  @override
  String assistantActionChoice(String target) {
    return 'I choose $target. Continue with this listing.';
  }

  @override
  String get bookingResources => 'Campus resources';

  @override
  String get bookingMine => 'My resource bookings';

  @override
  String get bookingNoResources => 'No resources are available in your areas.';

  @override
  String get bookingNoSlots => 'No slots on this day.';

  @override
  String get bookingNoBookings => 'You have no resource bookings.';

  @override
  String get bookingBook => 'Book slots';

  @override
  String get bookingAvailable => 'Available';

  @override
  String get bookingUnavailable => 'Unavailable';

  @override
  String get bookingReservedByYou => 'Booked by you';

  @override
  String get bookingPreviousDay => 'Previous day';

  @override
  String get bookingNextDay => 'Next day';

  @override
  String get bookingRefresh => 'Refresh slots';

  @override
  String get bookingOneFewer => 'One fewer slot';

  @override
  String get bookingOneMore => 'One more slot';

  @override
  String get bookingBack => 'Back';

  @override
  String get bookingConfirm => 'Confirm booking';

  @override
  String get bookingJoinQueue => 'Join waitlist';

  @override
  String get bookingLeaveQueue => 'Leave waitlist';

  @override
  String get bookingDecline => 'Decline offer';

  @override
  String get bookingAccept => 'Accept offer';

  @override
  String get bookingCancel => 'Cancel booking';

  @override
  String get bookingCancelled => 'Cancelled';

  @override
  String get bookingCancelConfirm =>
      'Cancel this booking and release all of its slots?';

  @override
  String get bookingBusy =>
      'A slot is no longer available. Choose another slot or join its waitlist.';

  @override
  String get bookingLimit =>
      'This booking exceeds the daily or consecutive slot limit.';

  @override
  String get bookingInvalid => 'Choose available future slots on the grid.';

  @override
  String get bookingQueueFree => 'The slot is free now. You can book it.';

  @override
  String get bookingAlreadyStarted => 'This booking has already started.';

  @override
  String get bookingOfferUnavailable =>
      'This waitlist offer is no longer available.';

  @override
  String get bookingOfferNotification => 'Resource waitlist offers';

  @override
  String get bookingReminderNotification => 'Resource booking reminders';

  @override
  String get bookingOpenResource => 'Open resource';

  @override
  String bookingTimeRange(String start, String end) {
    return '$start – $end';
  }

  @override
  String bookingQueuePosition(int position) {
    return 'Waitlist position: $position';
  }

  @override
  String bookingOfferUntil(String time) {
    return 'Offered to you until $time';
  }

  @override
  String bookingSlotCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count slots',
      one: '$count slot',
    );
    return '$_temp0';
  }

  @override
  String get listingPanePrompt => 'Choose a listing to see its details';

  @override
  String get chatPanePrompt => 'Choose a chat to see its messages';

  @override
  String get keyboardHelpTitle => 'Keyboard shortcuts';

  @override
  String get keyboardMove => 'Move focus forward or back';

  @override
  String get keyboardActivate => 'Activate the focused control';

  @override
  String get keyboardActivateKeys => 'Enter or Space';

  @override
  String get keyboardDismiss => 'Close a dialog or sheet';

  @override
  String get keyboardSearch => 'Search the feed, catalog, or chats';

  @override
  String get keyboardCreateKeys => 'Ctrl+Alt+N';

  @override
  String get listingKindLostAndFound => 'Lost and found';

  @override
  String get lostFoundLost => 'I lost something';

  @override
  String get lostFoundFound => 'I found something';

  @override
  String get lostFoundItem => 'Item';

  @override
  String get lostFoundDocument => 'Document';

  @override
  String get lostFoundDocumentType => 'Document type';

  @override
  String get lostFoundStudentId => 'Student ID';

  @override
  String get lostFoundPass => 'Campus pass';

  @override
  String get lostFoundPassport => 'Passport';

  @override
  String get lostFoundOtherDocument => 'Other document';

  @override
  String get lostFoundPlace => 'Place';

  @override
  String get lostFoundDate => 'Date lost or found';

  @override
  String get lostFoundPhotosForbidden =>
      'Document notices show the type and place. Photos are forbidden.';

  @override
  String get lostFoundClaim => 'This is mine';

  @override
  String get lostFoundReport => 'I found it';

  @override
  String get lostFoundClaimDescription => 'Describe what you lost';

  @override
  String get lostFoundClaimPrivacy =>
      'Only you and the author can see this description.';

  @override
  String get lostFoundResponses => 'Responses';

  @override
  String get lostFoundNoResponses => 'No responses yet';

  @override
  String get lostFoundSelectOwner => 'Select owner';

  @override
  String get lostFoundAcceptFinder => 'Accept response';

  @override
  String get lostFoundSelected => 'Response selected';

  @override
  String get lostFoundReserve => 'In reserve';

  @override
  String get lostFoundReject => 'Reject';

  @override
  String get lostFoundConflict =>
      'The notice or response has changed. Refresh and try again.';

  @override
  String get pointsTitle => 'Time bank';

  @override
  String get pointsMode => 'Terms of participation';

  @override
  String get pointsModeFree => 'Free';

  @override
  String get pointsModePaid => 'For points';

  @override
  String get pointsDuration => 'Duration in minutes';

  @override
  String get pointsDurationHint => '1 point per hour, in 30-minute increments';

  @override
  String get pointsDurationInvalid =>
      'Enter a positive multiple of 30 minutes.';

  @override
  String pointsTerms(String amount) {
    return 'For points · $amount points';
  }

  @override
  String pointsAvailable(String amount) {
    return 'Available · $amount points';
  }

  @override
  String pointsBalanceSummary(String balance, String reserved) {
    return 'Balance $balance · Reserved $reserved';
  }

  @override
  String pointsSelectionReserve(String amount) {
    return 'Accepting reserves $amount points for this interaction.';
  }

  @override
  String pointsSelectionEarn(String amount) {
    return 'You’ll receive $amount points when this interaction is completed.';
  }

  @override
  String get pointsInsufficient =>
      'There are not enough available points to reserve this interaction.';

  @override
  String get pointsJournal => 'Points journal';

  @override
  String get pointsJournalEmpty => 'No point operations yet.';

  @override
  String get pointsLoadMore => 'Load more operations';

  @override
  String get pointsEntryStart => 'Starting balance';

  @override
  String get pointsEntryReserve => 'Points reserved';

  @override
  String get pointsEntryRelease => 'Reserve released';

  @override
  String get pointsEntryReceived => 'Points received';

  @override
  String get pointsEntrySent => 'Points transferred';

  @override
  String get pointsEntryDelete => 'Account balance cleared';

  @override
  String get pointsEntryOther => 'Point operation';

  @override
  String get calendarSubscriptionTitle => 'Calendar subscription';

  @override
  String get calendarSubscriptionHelp =>
      'Add the link to your calendar to receive schedule changes and cancellations. Anyone with the link can see your schedule. Replacing the link disables the previous one.';

  @override
  String get calendarSubscriptionActive => 'Subscription active';

  @override
  String get calendarSubscriptionDisabled => 'Subscription off';

  @override
  String get calendarLinkUnavailable =>
      'Replace the link to make it available on this device.';

  @override
  String get calendarCreateLink => 'Create link';

  @override
  String get calendarReplaceLink => 'Replace link';

  @override
  String get calendarCopyLink => 'Copy link';

  @override
  String get calendarDisableLink => 'Disable subscription';

  @override
  String get calendarLinkCopied => 'Calendar link copied';

  @override
  String get calendarAdd => 'Add to calendar';

  @override
  String get resourceManagementTitle => 'My resources';

  @override
  String get resourceManagementForbidden =>
      'You do not manage any resource areas.';

  @override
  String get resourceManagementCreate => 'Create resource';

  @override
  String get resourceManagementEdit => 'Edit resource';

  @override
  String get resourceManagementArchived => 'Archived';

  @override
  String get resourceManagementArchive => 'Archive resource';

  @override
  String get resourceManagementArchiveHint =>
      'Existing bookings will remain valid. Waitlist entries will be closed.';

  @override
  String get resourceManagementSave => 'Save';

  @override
  String get resourceManagementNameRu => 'Name in Russian';

  @override
  String get resourceManagementNameEn => 'Name in English';

  @override
  String get resourceManagementDescription => 'Description';

  @override
  String get resourceManagementMeetingCapacity => 'Verified meeting-room seats';

  @override
  String get resourceManagementMeetingCapacityHint =>
      'Leave blank for equipment or an unverified room.';

  @override
  String get resourceManagementMeetingCapacityInvalid =>
      'Enter a positive whole number of seats.';

  @override
  String get resourceManagementArea => 'Area';

  @override
  String get resourceManagementStep => 'Slot length in minutes';

  @override
  String get resourceManagementConsecutive => 'Consecutive slots per person';

  @override
  String get resourceManagementDaily => 'Daily slots per person';

  @override
  String get resourceManagementHours => 'Opening hours';

  @override
  String get resourceManagementAddHours => 'Add opening window';

  @override
  String get resourceManagementRemoveHours => 'Remove opening window';

  @override
  String get resourceManagementDay => 'Day of the week';

  @override
  String get resourceManagementOpens => 'Opens';

  @override
  String get resourceManagementCloses => 'Closes';

  @override
  String get resourceManagementTimeFormat => 'HH:mm';

  @override
  String get resourceManagementTime => 'Use HH:mm. End of day is 24:00.';

  @override
  String get resourceManagementRequired => 'Required';

  @override
  String get resourceManagementInteger => 'Enter a whole number';

  @override
  String resourceManagementRetryAfter(String date) {
    return 'Current commitments end by $date. Try saving the changes after that.';
  }

  @override
  String resourceManagementPending(String date) {
    return 'Schedule or area change pending until $date.';
  }

  @override
  String get disputePoints => 'Points amount';

  @override
  String get disputeOpenPoints => 'Dispute amount';

  @override
  String get disputeDecisionReducePoints => 'Reduce the points transfer';

  @override
  String get disputeDecisionCancelPoints => 'Cancel the points transfer';

  @override
  String get pointsEntryCompensation => 'Dispute adjustment';

  @override
  String get timelinePointsMonthlyLimit => 'Monthly points limit applied';

  @override
  String timelinePointsCredited(String credited, String reserved) {
    return 'Transferred $credited of $reserved points';
  }

  @override
  String disputePointsRefunded(String refunded, String requested) {
    return 'Points refunded: $refunded of $requested';
  }

  @override
  String get disputePointsBalanceFloor =>
      'The available balance limited the refund.';

  @override
  String get disputePointsAccountClosed =>
      'The refund could not be applied because a points account was closed.';

  @override
  String get listingKindRide => 'Ride';

  @override
  String get rideCreate => 'Publish a ride';

  @override
  String get rideEdit => 'Edit ride';

  @override
  String get rideEditorReadOnly =>
      'The title, description and audience are fixed. Participants are notified if departure details change.';

  @override
  String get rideDepartureTime => 'Departure time';

  @override
  String get rideDeparturePlace => 'Departure place';

  @override
  String get rideDestination => 'Destination';

  @override
  String rideDepartureValue(String value) {
    return 'Departure: $value';
  }

  @override
  String rideDeparturePlaceValue(String value) {
    return 'Meeting point: $value';
  }

  @override
  String rideDestinationValue(String value) {
    return 'Destination: $value';
  }

  @override
  String get rideTimeInvalid => 'Departure must be in the future.';

  @override
  String get rideCostNotice => 'Campus does not split the cost.';

  @override
  String get rideAttendanceTitle => 'Ride check-in';

  @override
  String get chatRideGroup => 'Ride group';

  @override
  String get rideNoShowAction => 'The ride did not take place';

  @override
  String get rideNoShowResultAction => 'Ride result';

  @override
  String get savedSearchesTitle => 'Saved searches';

  @override
  String get savedSearchSave => 'Save search';

  @override
  String get savedSearchName => 'Search name';

  @override
  String get savedSearchRename => 'Rename search';

  @override
  String get savedSearchDelete => 'Delete search';

  @override
  String get savedSearchDeleteConfirm => 'Delete this saved search?';

  @override
  String get savedSearchEmpty => 'Save a search from the feed to find it here.';

  @override
  String get savedSearchSaved => 'Search saved';

  @override
  String get savedSearchLimit => 'Delete a saved search before adding another.';

  @override
  String get notificationTypeSavedSearch => 'New listings for saved searches';

  @override
  String get savedSearchOpen => 'Open search';

  @override
  String get telegramLinkAtSignIn => 'Link Telegram for future sign-ins';

  @override
  String get telegramProfileTitle => 'Telegram sign-in';

  @override
  String get telegramProfileLinked => 'Telegram account linked';

  @override
  String get telegramProfileUnlinked =>
      'Sign in from this Telegram account next time';

  @override
  String get telegramLink => 'Link';

  @override
  String get telegramUnlink => 'Unlink';

  @override
  String get telegramLinkConflict =>
      'This Telegram account or Campus account already has a link. You can sign in with just your email code.';

  @override
  String get telegramLaunchInvalid =>
      'Reopen Campus from Telegram to link your account.';

  @override
  String get telegramSignInUnavailable =>
      'Telegram sign-in is unavailable. Use your email code.';

  @override
  String get foodReplacementLifetime => 'New food availability (minutes)';

  @override
  String get foodLifetime => 'Food availability (minutes)';

  @override
  String foodLifetimeLimit(int minutes) {
    return 'Default and maximum: $minutes min';
  }

  @override
  String foodLifetimeInvalid(int minutes) {
    return 'Enter a whole number from 1 to $minutes.';
  }

  @override
  String get foodWarning =>
      'I understand that Campus does not check food quality and that alcohol, tobacco, and medicines are prohibited.';

  @override
  String get foodWarningRequired =>
      'Confirm the food-sharing warning to publish.';

  @override
  String get foodTimeEnded => 'Food offer expired';

  @override
  String foodTimeLeftMinutes(int minutes) {
    return 'Food available for $minutes min';
  }

  @override
  String foodTimeLeftHours(int hours, int minutes) {
    return 'Food available for $hours h $minutes min';
  }

  @override
  String get skillMatchesTitle => 'Skill matches';

  @override
  String get skillMatchesAll => 'All matches';

  @override
  String get skillMatchesEmpty => 'No skill matches yet';

  @override
  String get skillMatchesHide => 'Hide suggestion';

  @override
  String skillMatchesSimilar(String skill, String viewerSkill) {
    return '$skill ≈ $viewerSkill';
  }

  @override
  String skillMatchesCan(String skills) {
    return 'Can teach: $skills';
  }

  @override
  String skillMatchesWants(String skills) {
    return 'Wants to learn: $skills';
  }

  @override
  String get profileBadges => 'Badges';

  @override
  String get profileBadgeProgress => 'Progress toward other badges';

  @override
  String profileBadgeCount(int current, int target) {
    return '$current of $target';
  }

  @override
  String get profileBadgeBlockedByNoShows =>
      'A counted no-show prevents this award.';

  @override
  String get notificationTypeBadgeAwarded => 'Badge earned';

  @override
  String get translateText => 'Translate';

  @override
  String get showOriginalText => 'Show original';

  @override
  String get translationConsentRequired =>
      'Translation requires consent to send requests to the AI provider.';

  @override
  String get translationQuotaExceeded => 'The AI quota has been reached.';

  @override
  String get translationUnavailable =>
      'Translation is temporarily unavailable.';

  @override
  String get clubCatalogTitle => 'Clubs';

  @override
  String get clubCatalogSearch => 'Search by name or description';

  @override
  String get clubCatalogSort => 'Sort by';

  @override
  String get clubCatalogByActivity => 'Latest publication';

  @override
  String get clubCatalogByName => 'Name';

  @override
  String get clubCatalogEmpty => 'No clubs found.';

  @override
  String get clubCatalogLoadMore => 'Load more clubs';

  @override
  String clubCatalogPostCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count publications',
      one: '1 publication',
    );
    return '$_temp0';
  }

  @override
  String get clubCatalogInactive => 'Inactive';

  @override
  String get clubCatalogSimilar => 'Clubs with similar names';

  @override
  String get communitiesTitle => 'Community pages';

  @override
  String get communitiesEmpty => 'No community pages yet';

  @override
  String get communityClub => 'Club';

  @override
  String get communityDormitory => 'Dormitory';

  @override
  String get communityFaculty => 'Faculty';

  @override
  String get communityFrozen => 'Frozen';

  @override
  String get pageSubscribe => 'Subscribe';

  @override
  String get pageSubscribed => 'Subscribed';

  @override
  String pageSubscriberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count subscribers',
      one: '1 subscriber',
    );
    return '$_temp0';
  }

  @override
  String get subscriptionFeedTitle => 'Subscription feed';

  @override
  String get subscriptionFeedEmpty => 'No new posts or listings';

  @override
  String get subscriptionFeedReload => 'Refresh feed';

  @override
  String get subscriptionFeedMore => 'Show more';

  @override
  String get subscriptionFeedLoadFailed => 'Could not load the feed';

  @override
  String get subscriptionFeedOpenListing => 'Open listing';

  @override
  String get subscriptionFeedOpenPage => 'Open page';

  @override
  String get subscriptionFeedWindow =>
      'Refresh to start a new view of the feed.';

  @override
  String get pageSubscriptionsTitle => 'My subscriptions';

  @override
  String get pageSubscriptionsEmpty => 'You have no page subscriptions.';

  @override
  String get pageSubscriptionsPrevious => 'Previous page';

  @override
  String get pageSubscriptionsNext => 'Next page';

  @override
  String get notificationTypePagePublication =>
      'New posts from pages you follow';

  @override
  String get notificationOpenPage => 'Open page';

  @override
  String get communityCreateClub => 'Create club';

  @override
  String get communityName => 'Name';

  @override
  String get communityDescription => 'Description';

  @override
  String get communityCover => 'Choose cover';

  @override
  String get communityReplaceCover => 'Replace cover';

  @override
  String get communityPosts => 'Posts';

  @override
  String get personalPageTitle => 'Personal page';

  @override
  String get pageCommentPolicy => 'Who can comment';

  @override
  String get pageMorePosts => 'Load more posts';

  @override
  String get pageEveryone => 'Everyone';

  @override
  String get pageSubscribers => 'Subscribers';

  @override
  String get pageNobody => 'Nobody';

  @override
  String get pageCloseComments => 'Close comments';

  @override
  String get pageOpenComments => 'Reopen comments';

  @override
  String get pageUnavailable => 'This page is unavailable.';

  @override
  String get communityNoPosts => 'No posts yet';

  @override
  String get communityListings => 'Club listings';

  @override
  String get communityNoListings => 'No active club listings';

  @override
  String get communityNewPost => 'New post';

  @override
  String get communityAddEditor => 'Add co-editor';

  @override
  String get communityRemoveEditor => 'Remove co-editor';

  @override
  String get communityOfferTransfer => 'Offer ownership transfer';

  @override
  String get communityTransferPending => 'Ownership transfer pending';

  @override
  String get communityUserId => 'User ID';

  @override
  String get communityAccept => 'Accept transfer';

  @override
  String get communityCancel => 'Cancel';

  @override
  String get communitySave => 'Save';

  @override
  String get communityEdit => 'Edit post';

  @override
  String get communityDelete => 'Delete';

  @override
  String get communityDeletePost => 'Delete this post?';

  @override
  String get communityDeleteClub => 'Delete club';

  @override
  String get communityRetry => 'Retry';

  @override
  String get communityHidden => 'Hidden by moderation';

  @override
  String get communityHide => 'Temporarily hide';

  @override
  String get communityHideReason => 'Reason for hiding';

  @override
  String get communityEdited => 'Edited';

  @override
  String get communityPinned => 'Pinned';

  @override
  String get communityClosed => 'Comments closed';

  @override
  String get communityPinUntil => 'Pin until';

  @override
  String get communityUnpin => 'Unpin';

  @override
  String get communityPostBody => 'Post text';

  @override
  String get communityClubTag => 'Club tag';

  @override
  String get communityNoClubTag => 'No club tag';

  @override
  String get complaintTargetPublication => 'Community post';

  @override
  String get communityClubEvent => 'Publish a club event';

  @override
  String get communityNoEditableClubs => 'You have no clubs you can edit.';

  @override
  String get telegramBotTitle => 'Telegram notifications';

  @override
  String get telegramBotConnected => 'Connected';

  @override
  String get telegramBotDisconnected =>
      'Connect the bot to receive notifications in Telegram.';

  @override
  String get telegramBotPaused => 'Delivery paused';

  @override
  String get telegramBotConsentRequired =>
      'Allow cross-border transfer to connect the bot.';

  @override
  String get telegramBotConnect => 'Connect Telegram bot';

  @override
  String get telegramBotDisconnect => 'Disconnect bot';

  @override
  String get telegramBotNewLink => 'Get a new link';

  @override
  String get telegramBotConsentSettings => 'Consent settings';

  @override
  String get telegramBotOpen => 'Open in Telegram';

  @override
  String get telegramBotOpenFailed => 'Could not open Telegram. Try again.';

  @override
  String get telegramBotRefresh => 'Check connection';

  @override
  String get telegramBotCode => 'Code from the bot';

  @override
  String get telegramBotConfirm => 'Confirm connection';

  @override
  String get telegramBotInvalidCode => 'The code is invalid or expired.';

  @override
  String get forumTitle => 'Forum';

  @override
  String get forumSearch => 'Search discussions';

  @override
  String get forumEmptySections => 'No sections available';

  @override
  String get forumEmptyTopics => 'No topics found';

  @override
  String get forumEmptyReplies => 'No replies yet';

  @override
  String get forumNewTopic => 'New topic';

  @override
  String get forumEditTopic => 'Edit topic';

  @override
  String get forumTopicTitle => 'Topic title';

  @override
  String get forumText => 'Text';

  @override
  String get forumReplies => 'Replies';

  @override
  String get forumReply => 'Reply';

  @override
  String get forumEditReply => 'Edit reply';

  @override
  String get forumSolved => 'Solved';

  @override
  String get forumSolve => 'Mark as solved';

  @override
  String get forumUnsolve => 'Mark as unresolved';

  @override
  String get forumClosed => 'Closed';

  @override
  String get forumClose => 'Close topic';

  @override
  String get forumReopen => 'Reopen topic';

  @override
  String get forumHidden => 'Hidden by moderation';

  @override
  String get forumPin => 'Pin topic';

  @override
  String get forumUnpin => 'Unpin topic';

  @override
  String get forumPinUntil => 'Pin through';

  @override
  String forumPinUntilDate(String date) {
    return 'Pinned until $date';
  }

  @override
  String get forumReport => 'Report';

  @override
  String get forumConfirmDelete => 'Delete this content?';

  @override
  String get forumDeletedReply => 'Comment deleted';

  @override
  String get forumQuoteUnavailable => 'Quoted comment unavailable';

  @override
  String get forumPreviousPage => 'Previous page';

  @override
  String get forumNextPage => 'Next page';

  @override
  String get forumTopicReplyNotification => 'Replies to your forum topics';

  @override
  String get forumCommentReplyNotification => 'Replies to your forum comments';

  @override
  String get complaintTargetComment => 'Comment';

  @override
  String get campusReferenceTitle => 'Campus reference';

  @override
  String get campusReferenceQuestion => 'Your question';

  @override
  String get campusReferenceAsk => 'Ask';

  @override
  String get campusReferenceTextResults => 'Full-text results';

  @override
  String get campusReferenceNoAnswer =>
      'There is no answer in the rules or on the forum.';

  @override
  String get campusReferenceAskForum => 'Ask on the forum';

  @override
  String get campusReferenceOfficial => 'Official source';

  @override
  String get campusReferenceCommunity => 'Community answer';

  @override
  String get campusReferenceChooseSection => 'Choose a forum section';

  @override
  String campusReferenceVersion(int version) {
    return 'Version $version';
  }

  @override
  String get forumAcceptedReply => 'Accepted reply';

  @override
  String get forumAcceptReply => 'Mark as accepted';

  @override
  String get weeklyDigestTitle => 'Weekly digest';

  @override
  String get weeklyDigestInApp => 'In-app digest';

  @override
  String get weeklyDigestEmail => 'Email digest';

  @override
  String get weeklyDigestEmailLanguage => 'Digest email language';

  @override
  String get weeklyDigestEvents => 'Upcoming events';

  @override
  String get weeklyDigestPurchases => 'Open group purchases';

  @override
  String get weeklyDigestTopics => 'Popular dormitory discussions';

  @override
  String get weeklyDigestEmptySection => 'No items to show';

  @override
  String get weeklyDigestLoadFailed => 'Could not open the digest';

  @override
  String weeklyDigestReplies(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count replies',
      one: '1 reply',
    );
    return '$_temp0';
  }

  @override
  String get discussionSummary => 'At a glance';

  @override
  String get discussionSummaryClose => 'Close';

  @override
  String get discussionSummaryConsent =>
      'Allow sending requests to the AI provider to get a summary.';

  @override
  String get discussionSummaryQuota =>
      'The AI quota has been reached. Try again later.';

  @override
  String get discussionSummaryUnavailable => 'The AI summary is unavailable.';

  @override
  String get chatSummarySettings => 'Chat AI summary settings';

  @override
  String get chatSummarySwitch => 'Enable AI summaries';

  @override
  String get chatSummarySharing =>
      'When a member requests a summary, recent messages are sent to the AI provider with participant names masked.';

  @override
  String get chatSummaryAvailable => 'AI summaries available in this chat';

  @override
  String get chatSummaryEnabledEvent =>
      'AI summaries were enabled in this chat';

  @override
  String get chatSummaryDisabledEvent =>
      'AI summaries were disabled in this chat';

  @override
  String get campusSearchField => 'Search campus';

  @override
  String get campusSearchListings => 'Listings';

  @override
  String get campusSearchEmpty => 'No matching results';

  @override
  String get communityNewPoll => 'New poll';

  @override
  String get pollQuestion => 'Question';

  @override
  String pollOption(int number) {
    return 'Option $number';
  }

  @override
  String get pollAddOption => 'Add option';

  @override
  String get pollRemoveOption => 'Remove option';

  @override
  String get pollAnonymous => 'Anonymous poll';

  @override
  String get pollOpen => 'Open poll';

  @override
  String get pollMultiple => 'Allow multiple options';

  @override
  String get pollAllowChanges => 'Allow vote changes';

  @override
  String get pollDeadline => 'Set deadline';

  @override
  String get pollClearDeadline => 'Remove deadline';

  @override
  String get pollFutureDeadline => 'Choose a deadline in the future.';

  @override
  String pollEndsAt(String date) {
    return 'Ends at $date';
  }

  @override
  String get pollEnded => 'Voting ended';

  @override
  String get pollChooseSingle => 'Choose one option.';

  @override
  String get pollChooseMultiple => 'Choose one or more options.';

  @override
  String pollOptionVotes(int count) {
    return 'Votes: $count';
  }

  @override
  String pollYourChoice(int count) {
    return 'Your choice · Votes: $count';
  }

  @override
  String pollTotalVotes(int count) {
    return 'Total voters: $count';
  }

  @override
  String get pollYouVoted => 'You voted';

  @override
  String get pollVote => 'Vote';

  @override
  String get pollChangeVote => 'Change vote';

  @override
  String pollVoters(String option) {
    return 'Voters for $option';
  }

  @override
  String get pollNoVoters => 'No voters to show';

  @override
  String get pollPreviousVoters => 'Previous page';

  @override
  String get pollNextVoters => 'Next page';

  @override
  String get pollCloseVoters => 'Close';

  @override
  String get chatReact => 'React';

  @override
  String get chatReactionLike => 'Like';

  @override
  String get chatReactionLove => 'Love';

  @override
  String get chatReactionLaugh => 'Laugh';

  @override
  String get chatReactionWow => 'Surprised';

  @override
  String get chatReactionSad => 'Sad';

  @override
  String get chatReactionFailed => 'Couldn’t update your reaction. Try again.';

  @override
  String chatReactionCountLabel(String reaction, int count) {
    return '$reaction: $count';
  }

  @override
  String get chatPinsTitle => 'Pinned messages';

  @override
  String get chatPinsEmpty => 'No pinned messages';

  @override
  String get chatPinsUnavailable => 'Pinned messages are unavailable.';

  @override
  String chatPinnedMessage(int sequence) {
    return 'Message $sequence';
  }

  @override
  String get chatPinMessage => 'Pin message';

  @override
  String get chatUnpinMessage => 'Unpin message';

  @override
  String get chatPinLimit => 'Unpin a message before pinning another.';

  @override
  String get chatForwardAction => 'Forward';

  @override
  String get chatForwardTitle => 'Forward message';

  @override
  String get chatForwardChange => 'Choose another chat';

  @override
  String get chatForwardEmpty => 'No available chats on this page.';

  @override
  String get chatForwardUnavailable => 'The message or chat is unavailable.';

  @override
  String get chatForwardUnsupported =>
      'Only plain text without links, quotes, or attachments can be forwarded.';

  @override
  String get chatForwardStale =>
      'The preview is no longer current. Choose the chat again to review a fresh preview.';

  @override
  String get chatForwardUncertain =>
      'This message might already have been forwarded. Check the destination chat before starting again.';

  @override
  String get chatForwardBadge => 'Forwarded';

  @override
  String get pageThreadTitle => 'Comments';

  @override
  String get pageThreadClose => 'Close';

  @override
  String get pageThreadEmpty => 'No comments yet.';

  @override
  String get pageThreadMore => 'More comments';

  @override
  String get pageThreadRefresh => 'Refresh';

  @override
  String get pageThreadDraft => 'Write a comment';

  @override
  String get pageThreadClearReply => 'Cancel reply';

  @override
  String get pageThreadDeleted => 'Comment deleted.';

  @override
  String get pageThreadReadOnly => 'You can read comments but can’t post here.';

  @override
  String get pageThreadLoadFailed => 'Couldn’t load comments.';

  @override
  String get pageThreadUnavailable => 'Comments are unavailable.';

  @override
  String get pageThreadWriteFailed => 'Couldn’t post the comment.';

  @override
  String get pageThreadUncertain =>
      'The comment may already be posted. Check the thread before starting again.';

  @override
  String get pageThreadPosted => 'Comment posted.';

  @override
  String get publicationReactionsTitle => 'Reactions';

  @override
  String get publicationReactionsLoad => 'Load reactions';

  @override
  String get publicationReactionsError => 'Couldn’t update reactions.';

  @override
  String get publicationReactionsUncertain =>
      'The change may already be saved. Check before changing it again.';

  @override
  String get publicationReactionLike => 'Like';

  @override
  String get publicationReactionLove => 'Love';

  @override
  String get publicationReactionLaugh => 'Funny';

  @override
  String get publicationReactionWow => 'Wow';

  @override
  String get publicationReactionSad => 'Sad';

  @override
  String publicationReactionCount(String label, int count) {
    return '$label: $count';
  }

  @override
  String get publicationReactionsRefreshFailed =>
      'Reaction saved, but the counts couldn’t refresh.';

  @override
  String get publicationReactionsUnavailable => 'Reactions are unavailable.';

  @override
  String get pageManageCommentEdit => 'Edit comment';

  @override
  String get pageManageCommentDelete => 'Delete comment';

  @override
  String get pageManageCommentHide => 'Hide comment';

  @override
  String get pageManageCommentConfirmDelete => 'Delete your comment?';

  @override
  String get pageManageCommentConfirmHide =>
      'Hide this comment from other readers? You can’t undo this here.';

  @override
  String get pageManageCommentFailed => 'Couldn’t change the comment.';

  @override
  String get pageManageCommentUncertain =>
      'The change may already be saved. Refresh the thread to check.';
}
