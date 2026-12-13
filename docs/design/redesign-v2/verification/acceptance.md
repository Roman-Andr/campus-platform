# Soft Grid acceptance

## Scope and evidence rules

The #407 reconciliation on 2026-12-11 accounts for all **42 original and
50 added public Screen classes (92 total), across 75 families** in the
[registry](../screens.md), [catalog](../screen-catalog.json) and original
[inventory](../code-inventory.json). `verify_inventory.py` checks current
classes, registry rows and sections, every coverage row, its class mapping
and the existence of its test references. This is an inventory check,
not proof that every state or route has been exercised.

Shared implementations remain with their entry-point family: Home/Items,
listing-kind details and settings preferences. Create, filters, pickers,
gallery, documents, consent history and inline states belong to their
initiating screen. The unmatched-link page is a framework fallback.
The assistant is inventoried because it ships; its product acceptance
remains with its feature issues. The specification (§5.1.5 and §9) and
[vision](../../../vision.md) also require platform and accessibility trials.

Evidence below distinguishes fresh local runs, existing test coverage,
historical results, pending CI and blocked physical checks. Neither a
fixture, a golden, nor a green analyzer is real-device acceptance.

## Fresh local verification

Fixture changes are in `2bb6388a` and `5d84901b`, on top of `a6831ebb`.
All heavy local commands use `campus-heavy`, one command at a time.
No full client/backend suite has been run locally in this pass.

| Run on 2026-12-11 | Result | Boundary |
| --- | --- | --- |
| `dart format --output=none --set-exit-if-changed lib test integration_test` | PASS; 1,275 files, zero changes | Repeated at `1c7367b0`, including the keyboard-help addition. |
| `flutter analyze --no-pub` | PASS; no issues | Repeated at `1c7367b0`; static analysis, not rendered acceptance. |
| `flutter build apk --debug --no-pub --target-platform android-x64` | PASS at `1c7367b0` | Fresh native candidate; build alone is not a runtime check. |
| `python docs/design/redesign-v2/verify_inventory.py` | PASS; 42 + 50 classes, 75 families/registry entries/coverage rows | Six in-memory rejection cases also passed: missing registry row, duplicate section, stale/duplicate coverage ID, missing class and missing test file. Ruff check/format passed. |
| `core/router/app_shell_test.dart`, host UTC+3 | PASS; 50 tests | Golden comparisons without regeneration; synthetic API/realtime/DB. |
| Same app-shell suite, `TZ=UTC` | PASS; 50 tests | Independent process; no regeneration. |
| `core/time`, `core/design_system/adaptive_a11y_test.dart`, `core/design_system/motion_test.dart`, `features/chat/chat_list_redesign_test.dart`, `features/chat/conversation_view_test.dart`, `features/translation/translation_test.dart` | PASS; 51 tests | Formatter, offsets, adaptive layouts, semantics, reduced-motion and chat fixtures. |
| `features/settings/settings_widget_test.dart` | PASS; four tests | Includes Settings → keyboard help → Back in RU/EN, 320 × 640, DPR 1, 200% text; final shortcut remains reachable. |
| Added-family regression group below | PASS; 50 tests | Includes the same four settings tests; counts must not be summed as unique tests. Drift emitted multiple-database warnings; these were not suppressed. |

The added-family group is reproducible from `app/`:

```sh
campus-heavy flutter test --no-pub --reporter expanded \
  test/features/settings/settings_widget_test.dart \
  test/features/listings/saved_searches_test.dart \
  test/features/listings/lost_and_found_test.dart \
  test/features/skill_matches/skill_matches_test.dart \
  test/features/booking/booking_grid_test.dart \
  test/features/booking/booking_widget_test.dart \
  test/features/booking/resource_management_test.dart \
  test/features/calendar/calendar_test.dart \
  test/features/points/time_bank_test.dart \
  test/features/communities/community_screen_test.dart \
  test/features/campus_reference/reference_screen_test.dart \
  test/features/forum/forum_test.dart \
  test/features/notifications/weekly_digest_test.dart
```

Full Flutter tests, generated-code checks, release APK and required `ci`
and `pr-title` checks are **PENDING current-branch CI**. Updating this
report also triggers the [Android acceptance workflow][android-ci]. Its
seven real-API journeys are **PENDING for this branch**, not inherited
from an earlier PR. Sign-in uses the API, worker and Mailpit. Listing
jobs use PostgreSQL/Redis; the photo journey also uses RustFS and a test
picker. They cover listing photos, not a native two-party chat-photo run.

## Golden changes and visual limitations

There are **113 tracked PNG baselines**. Their existence is not a claim
that all 113 were visually inspected in this pass. Fixtures use synthetic
states, local Manrope/icon fonts where needed, explicit viewports and
selected RU/EN, light/dark, palette and enlarged-text variants.

The three changed files are `core/router/goldens/chats_360.png`,
`chats_900.png` and `chats_1440.png` under `app/test`. The old fixture's
`Europe/Moscow` offset matched the host's UTC+3 but not the UTC runner.
Production formatting legitimately hides a redundant zone annotation;
that changed the bubble width. The fixture now uses a profile without a
city zone and fixed device-local 15:42. Production formatting is unchanged.
Assertions check the timestamp, absent zone suffix and healthy realtime.

| Changed baseline | Changed pixel bounding box, half-open | Result outside the box |
| --- | --- | --- |
| `chats_360.png` | (98, 132)–(286, 200) | Identical pixels |
| `chats_900.png` | (608, 132)–(796, 200) | Identical pixels |
| `chats_1440.png` | (1058, 132)–(1246, 200) | Identical pixels |

Changes are confined to the message's time label and bubble width. A
byte-only re-encoding of `listing_1440.png` was excluded after full RGBA
equality was checked. Failure images are ignored, not committed.

**Perceptual review remains unverified:** the image-preview tool returned
no visible image for PNG/JPEG originals or crops. Pixel comparisons,
bounding boxes and widget assertions were inspected; they are not a
substitute for viewing each changed image. The criterion that every
golden difference has been visually reviewed is therefore not marked
complete. The [26 design boards](../boards.md) remain design intent;
there is no fresh numerical 80–90% similarity measurement.

## Coverage matrix

Exactly one row per catalog family follows. Paths are relative to
`app/test`; this column names existing tests, not successful fresh runs.
`G` means a checked-in golden fixture exists; `W` means widget assertions;
`D` means domain/provider tests. These labels do not imply every class or
state has a dedicated golden. Fresh executions are listed above; the
rest await current-branch CI. Explicit partial entries must not be read
as complete family coverage.

| ID | Screen classes / shared surface | Existing automated fixtures | Boundary or remaining device scope |
| --- | --- | --- | --- |
| A01 | `SignInEmailScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/auth/cold_sign_in_test.dart` | Real-API sign-in pending CI; native autofill and IME remain manual. |
| A02 | `SignInCodeScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/auth/cold_sign_in_test.dart` | Wrong/delayed code and retry fixtures; real delivery pending CI. |
| A03 | `SignInNameScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/auth/sign_in_test.dart` | Registration journey pending CI; large-text/IME device check remains. |
| A04 | `ProfileFormScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/profile/profile_golden_test.dart` | Shared onboarding/editor variants; server-backed onboarding pending CI. |
| A05 | `ProfilePhotoStepScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/profile/profile_test.dart` | Synthetic photo state; native picker/permission recovery remains manual. |
| A06 | `ProfileSkillsStepScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/profile/profile_test.dart` | Synthetic initial skills; full onboarding pending CI. |
| A07 | `ConsentsScreen` | G/W/D: `features/access/access_flow_golden_test.dart`, `features/consents/consents_test.dart`, `features/consents/consent_history_test.dart` | Consent gate/retry/history fixtures; native document launch remains manual. |
| A08 | `UpdateRequiredScreen` | G/W: `features/access/access_flow_golden_test.dart`, `features/update/update_required_screen_test.dart` | Gate, failed download launch and recheck fixtures; native store launch remains manual. |
| A09 | `AccountAccessLoadingScreen` | W: `features/account_restriction/blocked_account_test.dart` | Access-check title asserted after offline revocation; no dedicated visual baseline. |
| A10 | `AnnualStatusScreen` | W/D: `features/profile/annual_status_test.dart` | RU/EN, server confirmation instant and zone; annual native run remains manual. |
| A11 | `AffiliationScreen`, `AffiliationCodeScreen` | W/D: `features/affiliations/affiliation_widget_test.dart`, `features/affiliations/affiliation_test.dart` | Guidance, signed/rotating code fixtures; real scanning remains manual. |
| A12 | `HeadmanRosterScreen`, `HeadmanScanScreen` | W: `features/affiliations/affiliation_widget_test.dart` | Paging, role refusals and fake camera; native camera and real role change remain manual. |
| H01 | `HomeScreen` | G/W: `features/listings/discovery_golden_test.dart`, `core/router/app_shell_test.dart` | Populated/empty/photo, bento and shell; five native discovery routes remain manual. |
| H02 | `HomeScreen` (search/catalog variant) | G/W/D: `features/listings/discovery_golden_test.dart`, `features/listings/feed_filters_widget_test.dart`, `features/listings/listing_search_test.dart` | Query/filter behavior and catalog layout; native keyboard search remains manual. |
| H03 | `FavoritesScreen` | G/W: `features/listings/discovery_golden_test.dart`, `features/listings/my_listings_test.dart` | Bookmark rollback, unavailable content and paging fixtures. |
| H04 | Create sheet (no separate public class) | W: `core/router/app_shell_test.dart` | RU/EN, light/dark, focus return and large text; physical input is blocked. |
| H05 | `SkillMatchesScreen` | W/D: `features/skill_matches/skill_matches_test.dart` | Feed → matches → profile/Back/hide/chat, cursor, RU/EN and empty fixtures. |
| H06 | `SavedSearchesScreen`, `SavedSearchFeedScreen` | W/D: `features/listings/saved_searches_test.dart` | Save/open/rename/delete, restored filters, notification link and idempotency fixtures. |
| L01 | `ListingScreen`, `ItemListingScreen`, `ServiceListingScreen`, `CollectiveListingScreen`, `LostAndFoundScreen` | G/W: `core/router/app_shell_test.dart`, `features/listings/item_listing_widget_test.dart`, `features/listings/service_listing_golden_test.dart`, `features/listings/event_widget_test.dart`, `features/listings/purchase_widget_test.dart`, `features/listings/lost_and_found_test.dart` | Listing-kind fixtures; giveaway/exchange/help/event/purchase/photo real-API jobs pending CI. Loan, skills, publication and lost/found remain fixture/device scope. |
| E01 | `CreateListingScreen` | G/W/D: `features/listings/item_editor_golden_test.dart`, `features/listings/item_editor_test.dart`, `features/listings/loan_create_widget_test.dart` | Item/draft/loan variants; photo-publish real-API journey pending CI. |
| E02 | `CreateSkillScreen` | G/W: `features/listings/listing_editor_golden_test.dart`, `features/listings/skills_widget_test.dart` | Required fields, duration/modes; native picker/IME remains manual. |
| E03 | `CreateHelpScreen` | G/W: `features/listings/listing_editor_golden_test.dart`, `features/listings/help_widget_test.dart` | Deadline/200%/IME and error reachability; real-API help pending CI. |
| E04 | `CreateEventScreen` | G/W: `features/listings/collective_editors_test.dart`, `features/listings/event_widget_test.dart` | Schedule, roles, restored photo draft and 200%; real-API event pending CI. |
| E05 | `EventEditScreen` | W: `features/listings/event_widget_test.dart` | Direct edit route, capacity validation, conflict and versioned PATCH; no dedicated edit golden. |
| E06 | `CreatePurchaseScreen` | G/W: `features/listings/collective_editors_test.dart`, `features/listings/purchase_widget_test.dart` | Purchase preview/editor fixtures; real-API purchase pending CI. |
| E07 | `CreatePublicationScreen` | G/W: `features/listings/collective_editors_test.dart`, `features/listings/event_widget_test.dart` | Audience/expiry and refusal fixtures; real headman role run remains manual. |
| E08 | `CreateLostAndFoundScreen` | W: `features/listings/lost_and_found_test.dart` | Document-only publication excludes title/description/photos; private claim validation. No dedicated golden. |
| B01 | `BookingResourcesScreen`, `ResourceSlotsScreen`, `MyResourceBookingsScreen` | W/D: `features/booking/booking_widget_test.dart`, `features/booking/booking_grid_test.dart` | PARTIAL: slots/calendar/cancel fixtures do not mount the resource-list screen. Real booking/device run remains manual. |
| B02 | `ResourceManagementScreen` | W: `features/booking/resource_management_test.dart` | Server role denial, field errors, archive, deferred edit and idempotency; no dedicated golden. |
| M01 | `MyListingsScreen` | G/W/D: `features/listings/my_activity_test.dart`, `features/listings/my_listings_test.dart` | Activity, own listings, cached data and queue/offer fixtures. |
| M02 | `InteractionTimelineScreen` | G/W: `features/listings/my_activity_test.dart`, `features/listings/interaction_timeline_test.dart` | Ordered/paged events, actor/zone/offline markers and recovery fixtures. |
| M03 | `MeetingScreen` | G/W: `features/listings/interaction_redesign_golden_test.dart`, `features/listings/meeting_widget_test.dart` | Place/time, proposals and large text; real-API meeting steps pending CI. |
| M04 | `LessonFormScreen` | G/W: `features/listings/interaction_redesign_golden_test.dart`, `features/listings/skills_widget_test.dart` | Lesson options and negotiation fixtures; real lesson run remains manual. |
| M05 | `NoMeetingScreen` | G/W: `features/listings/interaction_redesign_golden_test.dart`, `features/listings/no_meeting_widget_test.dart` | Waiting/confirmation states; two-party native run remains manual. |
| M06 | `NoShowScreen` | G/W: `features/listings/interaction_redesign_golden_test.dart`, `features/listings/no_show_widget_test.dart` | Reason validation and server refusal fixtures; real deadline run remains manual. |
| M07 | `PlaceOfferScreen` | G/W/D: `features/listings/my_activity_test.dart`, `features/listings/waitlist_widget_test.dart`, `features/listings/waitlist_test.dart` | Countdown, expired notification link and offer actions; timed handoff remains manual. |
| M08 | `EventAttendanceScreen`, `OrganizerAttendanceScreen`, `ParticipantAttendanceScreen` | W/D: `features/listings/attendance_widget_test.dart`, `features/listings/attendance_test.dart` | Both roles, rotating/manual/fake-camera codes, reconnect and server window. Real camera/attendance remains manual. |
| M09 | `EventNoShowScreen` | G/W: `features/listings/interaction_redesign_golden_test.dart`, `features/listings/no_show_widget_test.dart` | Before-window and voting/refusal fixtures; actual timed window remains manual. |
| M10 | `PurchasePaymentScreen` | G/W: `features/listings/purchase_payment_widget_test.dart` | Participant/organizer claimed/confirmed/issued states; real-API payment/pickup pending CI. |
| Q01 | `QrPresenterScreen` | W: `features/qr/qr_widget_test.dart`, `features/qr/loan_qr_widget_test.dart` | Signed refresh/expiry/completion fixtures; native secure window remains manual. |
| Q02 | `QrScannerScreen` | W: `features/qr/qr_widget_test.dart`, `features/qr/qr_camera_widget_test.dart`, `features/qr/loan_qr_widget_test.dart` | Wrong/self/other codes, retry and fake camera; physical camera/permission recovery remains manual. |
| Q03 | `ConfirmationCodeScreen` | G/W: `features/qr/confirmation_code_test.dart`, `features/qr/confirmation_privacy_test.dart` | Mobile/desktop manual fallback, errors and protection-denied fixture; native capture protection remains manual. |
| Q04 | `OfflineQrScreen` | W/D: `features/qr/offline_qr_widget_test.dart`, `features/qr/offline_qr_queue_test.dart` | Explicit review, pending queue and replay fixtures; actual offline/reconnect remains manual. |
| C01 | `ChatsScreen` | G/W: `features/chat/chat_list_redesign_test.dart`, `core/router/app_shell_test.dart` | Empty/populated, unread/time and adaptive rail/master-detail; no real two-account chat acceptance here. |
| C02 | `ChatSearchScreen` | G/W/D: `features/chat/chat_search_screen_test.dart`, `features/chat/chat_search_history_test.dart`, `features/chat/chat_list_redesign_test.dart` | Query/history/result navigation fixtures; native search input remains manual. |
| C03 | `ChatScreen` | G/W/D: `features/chat/conversation_view_test.dart`, `features/chat/chat_screen_test.dart`, `features/chat/chat_queue_test.dart`, `features/chat/chat_photo_draft_test.dart`, `features/chat/chat_photo_uploader_test.dart` | Messages/replies/drafts/retry/photo providers; native picker, delivery and reconnect remain manual. |
| C04 | `AssistantScreen`, `TemporaryAssistantScreen`, `AssistantBookmarksScreen` | W/D: `features/assistant/assistant_test.dart`; W: `features/assistant/assistant_temporary_test.dart` | Streamed deltas, immutable parameters and explicit confirmation. Temporary draft/history clear on backgrounding or a covered route; late updates are discarded. No live assistant/model claim. |
| P01 | `ProfileScreen` | G/W: `features/profile/profile_golden_test.dart`, `features/profile/profile_reputation_test.dart` | Empty/own/restricted/reputation/links and editor variants. |
| P02 | `SkillsScreen` | G/W: `features/profile/profile_golden_test.dart`, `features/profile/profile_test.dart` | Skills fixture and profile editing behavior; native entry remains manual. |
| P03 | `AccountEmailsScreen` | G/W: `features/settings/settings_golden_test.dart`, `features/account_emails/account_emails_widget_test.dart` | Address linking/state/error fixtures; real email delivery remains manual. |
| P04 | `MessagePolicyScreen`, `DetailsPolicyScreen` | G/W: `features/settings/settings_golden_test.dart`, `features/privacy/privacy_widget_test.dart`, `features/public_profile/public_profile_widget_test.dart` | Both privacy routes, RU, confirmed saves and forbidden retry; Details has no dedicated golden. |
| P05 | `BlockedUsersScreen` | G/W: `features/settings/settings_golden_test.dart`, `features/privacy/privacy_widget_test.dart` | Server-confirmed unblocking, denied action and paging/retry fixtures. |
| P06 | `DevicesScreen` | G/W: `features/settings/settings_golden_test.dart`, `features/sessions/devices_test.dart` | Current/other sessions, revoke confirmation and errors; remote native client remains manual. |
| P07 | `SettingsScreen` | G/W: `features/settings/settings_golden_test.dart`, `features/settings/settings_widget_test.dart`, `core/router/app_shell_test.dart` | Hub, localized links, appearance/language independence and focus fixtures. |
| P08 | `PublicProfileScreen` | G/W: `features/profile/profile_golden_test.dart`, `features/public_profile/public_profile_widget_test.dart` | Public/private/review/large-text and relationship-action fixtures. |
| P09 | `SettingsPreferenceScreen` | G/W/D: `features/settings/settings_golden_test.dart`, `features/settings/settings_widget_test.dart`, `features/settings/settings_repository_test.dart` | Palette and brightness stored independently; native process restart remains manual. |
| P10 | `DataExportsScreen` | W: `features/data_exports/data_exports_widget_test.dart` | Request/refresh/download, signed URL validation and blocked-account entry; no dedicated golden. |
| P11 | `AccountDeletionScreen` | W: `features/account_deletion/account_deletion_test.dart` | Confirmation, obligation refusal, scheduled date/cancel and banner fixtures; no dedicated golden. |
| P12 | `KeyboardHelpScreen` | W: `features/settings/settings_widget_test.dart` | RU/EN Settings → help → Back at 200%, including reachable Ctrl+Enter. Physical input is blocked. |
| P13 | `CalendarSubscriptionScreen` | W/D: `features/calendar/calendar_test.dart` | Create/copy/rotate/disable, no stale link and idempotency; live subscription URLs must not enter evidence. |
| P14 | `PointsJournalScreen` | W/D: `features/points/time_bank_test.dart` | Private profile entry, next-page preservation and duration rules; no dedicated golden. |
| N01 | `NotificationsScreen` | G/W/D: `features/notifications/notifications_golden_test.dart`, `features/notifications/notifications_widget_test.dart` | Offer/group/read/large-text fixtures; native permission and tap-through remain manual. |
| N02 | `NotificationSettingsScreen`, `MutedChatsScreen` | G/W/D: `features/notifications/notifications_golden_test.dart`, `features/notifications/notification_settings_widget_test.dart` | Channel independence, quiet time, muted paging/retry and conflict reload; OS permission is simulated. |
| R01 | `ReviewScreen` | G/W/D: `features/reviews/review_golden_test.dart`, `features/reviews/review_widget_test.dart`, `features/reviews/review_test.dart` | Compose/wait/publish/conflict/expired/reply/role fixtures; real timed reveal remains manual. |
| R02 | `ProfileReviewsScreen` | W: `features/reviews/profile_reviews_widget_test.dart` | Published/replies/paging/realtime/empty/error and reputation retry; no dedicated route golden. |
| X01 | `ComplaintsScreen` | W/D: `features/complaints/complaints_widget_test.dart`, `features/complaints/complaint_submission_test.dart` | Complaint form, limits, server errors and stable retries; moderation stand remains manual. |
| X02 | `DisputeScreen` | W/D: `features/disputes/dispute_widget_test.dart`, `features/disputes/dispute_submission_test.dart` | Evidence/status/role/refusal fixtures; archived captures are not fresh runtime evidence. |
| X03 | `AppealsScreen`, `AppealSourceScreen`, `AppealScreen` | W/D: `features/appeals/appeal_widget_test.dart`, `features/appeals/appeal_submission_test.dart` | List/source/detail, eligibility, send/retry and decisions; real moderation stand remains manual. |
| X04 | `BlockedAccountScreen` | W: `features/account_restriction/blocked_account_test.dart` | Deep-link/Back protection, offline retry, revocation and reconnect fixtures, including narrow RU 200%. |
| COMM01 | `CommunitiesScreen`, `CommunityScreen` | W: `features/communities/community_screen_test.dart` | PARTIAL: page/polls/report/frozen fixtures do not mount the communities-list screen. No dedicated golden. |
| COMM02 | `ClubCatalogScreen` | W: `features/communities/community_screen_test.dart` | Search/order/cursor/dedup, frozen status and similar-name hints; no dedicated golden. |
| COMM03 | `MyPageSubscriptionsScreen` | W: `features/communities/community_screen_test.dart` | Private subscription pagination forward/Back; no dedicated golden. |
| COMM04 | `CampusReferenceScreen`, `ReferenceFragmentScreen` | W: `features/campus_reference/reference_screen_test.dart` | Full-text fallback → versioned fragment; no answer → section chooser → editable forum draft. |
| COMM05 | `SubscriptionFeedScreen` | W: `features/communities/community_screen_test.dart` | Explicit feed entry, exact card revalidation, session changes clear the feed. |
| forum | `ForumScreen`, `ForumSectionScreen`, `ForumTopicScreen` | W/D: `features/forum/forum_test.dart` | PARTIAL: only the topic is mounted (closed topic, quote, no reply); root and section lists lack direct widget coverage. |
| weekly-digest | `WeeklyDigestScreen` | W/D: `features/notifications/weekly_digest_test.dart` | RU three-section rendering, validated links and each item → Back; email delivery remains outside fixtures. |

## Shared checks and residual gaps

Existing `core/design_system/controls_golden_test.dart`,
`core/design_system/adaptive_a11y_test.dart`,
`core/design_system/theme_test.dart`, `core/design_system/motion_test.dart`
and `core/router/app_shell_test.dart` cover selected controls, themes,
contrast, Flutter semantics, simulated insets, focus and reduced motion.
They do not supply every family with an RU/EN × palette × brightness ×
text-scale × role × network Cartesian matrix. See the
[adaptive conditions](adaptive-accessibility.md#test-conditions).

Direct list-screen widget coverage is missing for `BookingResourcesScreen`,
`CommunitiesScreen`, `ForumScreen` and `ForumSectionScreen`. The catalog
includes them; related tests must not conceal these gaps. No new product
behavior is added to compensate for missing evidence in this PR.

## Runtime environment and current limitation

The following is a fresh native sign-in smoke on 2026-12-11, not a
completed authenticated journey or physical-device acceptance.

- Host: openEuler 24.03 LTS-SP1, Linux
  6.6.87.2-microsoft-standard-WSL2, x86_64, WSLg display available.
- SDK: Flutter 3.50.0 stable (`ab2912035e`), Dart 3.14.0;
  Java Temurin 21.0.12.1.
- Disposable AVD: `campus_407_acceptance`, Pixel 6 hardware profile,
  serial `emulator-5580`, Android 16/API 36, `google_apis` x86_64;
  reported model `sdk_gphone64_x86_64`, emulator 37.2.13.0 (build 16740729).
  Its data lives under ignored `app/build/acceptance-review`; the existing
  `campus_294_sentry` AVD was not reused or wiped. The disposable AVD was
  shut down after capture.
- System fingerprint:
  `google/sdk_gphone64_x86_64/emu64xa:16/BE2A.250530.026.F3/13894323:userdebug/dev-keys`.
  This is not the CI Android 14/API 34 environment (emulator 36.5.11,
  build 15261927).
- Viewport: 1080 × 2400 physical pixels, density 420 (DPR 2.625;
  approximately 411 × 914 logical pixels before system insets), rotated
  to 2400 × 1080. Font scale 1.0, then 2.0; app locales EN, then RU via
  Android per-app locale. System night mode off, default lavender palette;
  window/transition animation scales 1.0, no reduced-motion trial.
- Fresh APK source: `1c7367b0c248de1179f34b87c554fdb610e3828e`,
  version 0.1.0+1, package `io.github.romanandr.campus`;
  min SDK 26, target/compile SDK 36. SHA-256:
  `c5d42a1fb3a24c31f6c44fa1b4317b7dc65f406321bec48ecb53da93429c7285`.
  Built with the command above, installed successfully, then cold-started
  through `io.github.romanandr.campus/.MainActivity` (`Status: ok`).
- No custom API define or port reverse was set: native
  `http://localhost:8000` points to no stand in this AVD. No successful
  sign-in, code delivery, document fetch or authenticated flow is claimed.

Interactions used native `adb shell input` and UIAutomator trees against
the actual installed app, not a widget harness:

| Native smoke | Observed result | Boundary |
| --- | --- | --- |
| EN empty submit and invalid email `invalid` | Localized validation exposed; route stayed on sign-in | No real address or code request submitted |
| Focus email, type, submit with native IME | Entered value exposed; `mInputShown=true` and `mIsInputViewShown=true` | Synthetic adb input, not a physical keyboard |
| RU, system text 200%, portrait | Scroll reaches submit/documents; localized validation exists in the native tree | Semantics/reachability, not perceptual or spoken-output acceptance |
| Documents overlay → Android Back | Dialog closes; submit is exposed on sign-in again | Document load did not reach a verified data/error outcome |
| RU, 200%, short landscape | Scroll reaches submit; focused email coexists with the shown IME; Back dismisses IME without leaving the app | No full form, contrast or focus-order visual acceptance |

No `FATAL EXCEPTION`, `E/flutter`, `A RenderFlex` or `Unhandled Exception`
marker was found in the sampled 6,000-line logcat tail after the smoke.
That sampled absence is not a full error-monitoring or frame-profile result.

Fresh, unauthenticated captures contain only fixed UI copy and the
synthetic invalid input, no account session or secret:

| Capture | Conditions | Evidence limit |
| --- | --- | --- |
| [Email EN](407/android16-email-en.png) | Portrait, 100%, initial screen | Native screenshot captured; image preview unavailable |
| [Email RU](407/android16-email-ru-200.png) | Portrait, 200%, scrolled form | Native screenshot captured; image preview unavailable |
| [Landscape RU](407/android16-email-ru-200-landscape.png) | Landscape, 200%, submit reached | Native screenshot captured; image preview unavailable |
| [Landscape IME](407/android16-email-ru-200-landscape-ime.png) | Landscape, 200%, email focused | Native screenshot captured; image preview unavailable |

**Screenshot visual inspection remains unverified** for the same image
preview limitation as the changed goldens. UI trees and IME state confirm
interaction, not visual quality. No native motion profile was recorded.
No physical phone is connected. **TalkBack and physical keyboard/mouse
checks on a device are BLOCKED**, not passed. Synthetic input and Flutter
semantics assertions do not remove that blocker.

Never publish live QR/manual codes, tokens, temporary integration defines
or calendar subscription URLs. Use synthetic accounts; mask sensitive
areas before attaching any capture.

## Historical evidence (not current-branch verification)

[PR #589](https://github.com/Roman-Andr/campus-platform/pull/589), merged
2026-12-03, recorded 42 original + 28 added classes, 61 families and 107
baselines, with required CI and seven real-API Android journeys green.
Those counts and outcomes describe that revision, not this branch.
Its qualitative board comparisons and archived sensitive-flow captures
remain reference material only:

| Surface | Historical comparison / reference | Limit |
| --- | --- | --- |
| Email | [Before][email-before] · [Tracked fixture][email] · [Board 01](../boards/01-auth.webp) | Synthetic text and platform chrome differ. |
| Home | [Before][home-before] · [Tracked fixture][home] · [Photo variant][home-photo] · [Board 04](../boards/04-home.webp) | No fresh perceptual similarity score. |
| Chat | [Before][chat-before] · [List][chat] · [Dialog][dialog] · [Board 16](../boards/16-chats.webp) | Not a native two-party chat run. |
| Meeting | [Before][meeting-before] · [Form][meeting] · [RU][meeting-ru] · [Board 12](../boards/12-agreement.webp) | Fixture data differ; device input remains manual. |
| Settings | [Before][settings-before] · [Tracked fixture][settings] · [Board 20](../boards/20-settings.webp) | Not process-restart persistence evidence. |
| Inbox | [Before][inbox-before] · [Tracked fixture][inbox] · [Board 22](../boards/22-notifications.webp) | Not native notification permission evidence. |
| Details/navigation/QR/dispute | [Item](../reviews/397-giveaway.webp) · [Navigation](../reviews/522-navigation-light.webp) · [QR](../reviews/402-meeting.webp) · [Offline](../reviews/402-offline.webp) · [Dispute](../reviews/286/resolved.webp) | Archived renderings, not fresh candidate captures; QR obscured. |

## Physical Android acceptance

All items below remain unchecked; this PR delivers automated evidence,
not completion of the full physical acceptance criterion.

- [ ] Install the candidate APK configured for the test stand. Use
  synthetic accounts and a second client for two-party workflows. The
  API URL is compiled into the APK. Use a build with the stand URL set
  through `CAMPUS_API_URL` or forward the API over USB for a build
  using `localhost:8000`. Log device model, Android release and SDK,
  APK build/SHA, locale, system font scale, viewport, palette,
  brightness and reduced-motion setting.
- [ ] Start with sign-in and an incorrect code, onboarding, the consent
  gate and a return to the original route. Follow Home and the five
  discovery tiles. Exercise giveaway, exchange and loan; skill and
  help; event and attendance; purchase payment/pickup and headman
  publication. Fill an event, queue a second account and accept an
  offer from the notification.
- [ ] Show and scan a meeting QR. Deny/restore camera permission,
  return from Android settings and repeat around background/resume.
  Verify the manual fallback and offline pending → confirmed after
  reconnect. Verify screenshot/recording/recent-preview protection
  for QR, manual codes and camera. Mask sensitive areas in reports.
- [ ] Send/retry a chat photo and verify receipt on another account.
  Open consent history, revoke the other session and check its
  resulting state. Independently select palette/brightness, restart
  the process and verify persistence.
- [ ] **BLOCKED: no physical phone.** With TalkBack check focus order,
  labels, actions and error/status announcements. Repeat key routes
  with a physical keyboard/mouse (Tab, Shift+Tab, Enter, Back, pointer
  focus), overlay focus return and 200% text with IME. Sample both
  locales, palettes/light/dark, portrait and short landscape.
- [ ] Record normal/reduced-motion profiles with the
  [motion harness](../../foundation/motion.md#reproducible-profile).
  Attach sanitized `MOTION_PROFILE_JSON`, build/raster p95, over-budget
  frames and visible focus/delay observations for discovery, Create,
  detail and chat. No fresh native profile is available yet.

Keep device outcomes, sanitized screenshots and motion profiles with
acceptance evidence in #373. Do not turn blocked or pending items into
checked boxes solely because CI passed.

[email-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/access/goldens/email.png
[home-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/listings/goldens/discovery_home_populated.png
[chat-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/chat/goldens/chats_light.png
[meeting-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/listings/goldens/meeting_form.png
[settings-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/settings/goldens/hub.png
[inbox-before]: https://github.com/Roman-Andr/campus-platform/blob/eb12f4a/app/test/features/notifications/goldens/inbox.png
[email]: ../../../../app/test/features/access/goldens/email.png
[home]: ../../../../app/test/features/listings/goldens/discovery_home_populated.png
[home-photo]: ../../../../app/test/features/listings/goldens/discovery_home_photo.png
[chat]: ../../../../app/test/features/chat/goldens/chats_light.png
[dialog]: ../../../../app/test/features/chat/goldens/chat_mobile_personal.png
[meeting]: ../../../../app/test/features/listings/goldens/meeting_form.png
[meeting-ru]: ../../../../app/test/features/listings/goldens/meeting_form_ru.png
[settings]: ../../../../app/test/features/settings/goldens/hub.png
[inbox]: ../../../../app/test/features/notifications/goldens/inbox.png
[android-ci]: ../../../../.github/workflows/android-acceptance.yml
