# Responsive layout and accessibility

Issue #406 applies the baseline in ТЗ §5.1.5 and §9 and the decisions
in [vision.md](../../../vision.md). The same routes, data and actions
are available at every width. Compact layouts use bottom navigation.
The navigation rail starts at 720 logical pixels and page content stays
within the shared 840-pixel reading width. Web, desktop and Mini App
delivery remain in their original slice (#121). Final platform
acceptance belongs to #165 and redesign evidence to #407.

## Test conditions

| Dimension | Conditions |
| --- | --- |
| Viewport | 320 × 844 compact, 600 × 640 medium, 1100 × 640 wide, 640 × 320 landscape |
| Text and locale | System scale 100% and 200%, English and Russian |
| Keyboard | 170-pixel bottom inset in landscape, Tab and Shift+Tab, Enter, dismiss keyboard and check restored controls |
| Pointer and focus | Mouse hover and click, visible keyboard focus, browser or desktop window resize |
| Themes | Lavender, sage, sky and peach, each in light and dark |
| Reduced motion | Test both disable-animations and reduce-motion preferences for shared content, sheets and dialogs |
| Screen reader | Flutter semantics tree in CI and Android TalkBack on-device |

Viewport extremes are sampled across the automated suite. The scenarios
below define what to check per family. Goldens cover the states captured
by their fixtures. Checks for OS announcements, pointer behavior and
combinations absent from the listed fixtures require a manual pass.

## Screen families

IDs follow the [screen registry](../screens.md). Test names refer to
files under `app/test`.

| Family | Layout and accessibility checks | Automated evidence |
| --- | --- | --- |
| A01–A03 · Email, code, name | Scroll to errors and primary action with the keyboard open. Check email → submit, code paste/resend and first name → last name → continue. | `access_flow_golden_test.dart` |
| A04–A06 · Required profile, photo, skills | Campus selection, profile save, photo skip and skill actions remain reachable. Check labels for photo actions and removable selections. | `access_flow_golden_test.dart`, `profile_golden_test.dart` |
| A07–A08 · Consents, update | Reach required documents and accept/retry or update actions. Check headings and controls on large text. | `access_flow_golden_test.dart`, `consent_history_test.dart`, `update_required_screen_test.dart` |
| H01–H04 · Home, search/filters, favorites, create | Keep five discovery choices in the same screen-reader and Tab order in the grid and stacked layout. Check empty/cached/error states, selected navigation and focus return after closing Create. Resize with a live branch. | `adaptive_a11y_test.dart`, `app_shell_test.dart`, `discovery_golden_test.dart` |
| L01 · Listing details | Reach gallery, title, status, owner controls and primary CTA on item, skill/help, event, purchase and publication branches. Check that disabled actions have an explanation. | `service_listing_golden_test.dart`, `purchase_widget_test.dart`, `attendance_widget_test.dart` |
| E01–E03 · Item, skill and help editors | Check keyboard scrolling and validation, local draft retention, and reach save/send actions at large text. | `adaptive_a11y_test.dart`, `item_editor_golden_test.dart`, `listing_editor_golden_test.dart` |
| E04–E07 · Event create/edit, purchase and publication editors | Reach dates, capacity/price and visibility fields, then submission and validation feedback in the same order when resized. | `collective_editors_test.dart`, `listing_editor_golden_test.dart` |
| M01–M04 · My tasks, timeline, place/time, lesson options | Check current status, chronology and role-specific actions for both parties. Reach proposal fields and errors with IME. | `my_activity_test.dart`, `interaction_timeline_test.dart`, `interaction_redesign_golden_test.dart` |
| M05–M09 · Meeting alternatives, no-show, queue offer, event attendance and no-show | Check the explanation, status, confirmation and error for each action. Check scrolling in dense attendance states. | `my_activity_test.dart`, `interaction_redesign_golden_test.dart`, `attendance_widget_test.dart` |
| Q01–Q02 · Show/scan QR, manual and offline confirmation | Keep the code image, instructions, camera fallback and retry in logical order. Check that screen-reader labels omit secret payloads. | `qr_widget_test.dart`, `offline_qr_widget_test.dart`, `confirmation_privacy_test.dart` |
| C01–C03 · Chats, chat search and conversation | Check unread/read labels, search and scroll, reply context, composer and send action in short landscape and at large text. | `chat_list_redesign_test.dart`, `chat_search_screen_test.dart`, `conversation_view_test.dart` |
| P01–P02 · Profile and skills | Check own/public/restricted states, long identity and skill names, headings and edit/save. | `profile_golden_test.dart`, `public_profile_widget_test.dart` |
| P03–P07 · Emails, privacy, block list, devices, settings | Reach all settings and confirmation actions, check visible focus, selected palette/brightness and absence of sensitive IDs. | `account_emails_widget_test.dart`, `privacy_widget_test.dart`, `devices_test.dart`, `settings_golden_test.dart` |
| N01 · Inbox and notification preferences | Check unread states, links, quiet hours and save/retry with large text. | `notifications_golden_test.dart`, `notification_settings_widget_test.dart` |
| R01–R02 · Review, history and reputation | Check rating labels, text field and final action at large text. Reach eligibility and error explanations. | `review_golden_test.dart`, `profile_reviews_widget_test.dart` |
| Additional account routes · Annual status, affiliation and headman roster/scan, export and deletion | Check form and action visibility, status feedback, and read the name once on the scan result. | `annual_status_test.dart`, `affiliation_widget_test.dart`, `data_exports_widget_test.dart`, `account_deletion_test.dart` |
| Moderation · Complaints, disputes, appeals and blocked account | Check status/decision, attachment controls, reach explanation and retry. Keep actions governed by the existing state. | `complaints_widget_test.dart`, `dispute_widget_test.dart`, `appeal_widget_test.dart`, `blocked_account_test.dart` |
| Shared · Fields, feedback, focus and modals | Check text contrast at 4.5:1 and tested control outlines at 3:1 in all eight theme combinations. Check reduced-motion transitions and focus restoration. | `theme_test.dart`, `controls_golden_test.dart`, `motion_test.dart`, `app_shell_test.dart` |

## Changes from the review

- Discovery tiles now explicitly use the same order for keyboard and
  semantics in both layouts, with one name and description per control
  and a visible focus outline.
- The compact navigation bar drops out of focus traversal and semantics
  while the system keyboard covers it. Dismissing the keyboard restores
  navigation and leaves the current branch and input intact.
- The item editor's footer actions move into its scroll area when an
  open keyboard leaves a short viewport, so validation and submit stay
  reachable together.
- The headman scan result announces the holder's name through the visible
  title. Its avatar is decorative.

## Manual acceptance

Use the PR's Android build on a device with TalkBack, then repeat key
routes with a keyboard and mouse at the sizes above. Record the device,
Android version, build SHA, locale, text setting, theme, outcome, and
any repeated/missing announcements. Start with sign-in and consent,
discovery and Create, an editor with a validation error, QR and manual
confirmation, chat with the keyboard open, and settings. Confirm that
back from a modal restores focus and on-device animations respect the
system setting. Device TalkBack and physical input acceptance are
pending. GitHub's Linux widget suite exercises Flutter semantics,
simulated text scaling and insets, with no native screen reader.
