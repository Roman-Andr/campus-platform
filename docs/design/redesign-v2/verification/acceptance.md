# Soft Grid acceptance

This review covers Flutter at `0b07cfd4`. The [screen registry](../screens.md)
and [machine-readable catalog](../screen-catalog.json) account for all 42
classes from the original [inventory](../code-inventory.json) and 28 added
classes, across 61 families. The current router and feature-owned
full-screen presenters were checked against the catalog. For shared
implementations, variants stay with the family that owns their entry point
(for example, Home and Items, listing-kind details and settings preferences).
Create, filters, pickers, gallery, documents, consent history and other
overlays or inline states belong to their initiating screen. The router's
default unmatched-link error is a framework fallback.

The assistant entry under Chats is inventoried because it ships in this
code snapshot. Its product acceptance remains with the assistant's own
issues. The specification (§5.1.5 and §9) and [vision](../../../vision.md)
call for basic accessibility and platform trials. This pass records CI
and fixture results separately from physical Android interaction, including
TalkBack, device motion and real peripherals.

## Golden review

Reviewed all 107 checked-in PNG baselines across the controls and eight
feature directories. They use synthetic states. The Flutter fixtures load
local Manrope and icons where applicable, set explicit viewports and sample
RU/EN, light and dark palettes and enlarged text. CI uses Flutter 3.50.0
and compares against the tracked files via the standard client test job.

The comparisons below point to the first #407 audit revision
[`eb12f4a`](https://github.com/Roman-Andr/campus-platform/tree/eb12f4a270f2869e8bead9461e8050877058a5fe)
and the current golden of the same named fixture at the same dimensions.
Where fixture rows or labels changed, use the pair to assess layout and
hierarchy. The [26 design boards](../boards.md) provide design intent.
Their synthetic content, dimensions and platform chrome vary, so the
80–90% visual target is assessed qualitatively here. There is no numerical
similarity measurement.

| Surface | Fixture pair | Observation and residual difference |
| --- | --- | --- |
| Email, RU light, 390 × 844 | [Before][email-before] · [Current][email] · [01](../boards/01-auth.webp) | The larger centered brand, campus explanation, filled field and adjacent submit action are visible. Surface colors and vertical spacing differ from the board. The authorization copy reflects supported email addresses. |
| Populated Home, RU light, 390 × 844 | [Before][home-before] · [Current][home] · [04](../boards/04-home.webp) · [photo variant][home-photo] | The large Things tile and two rows of smaller tiles establish the hierarchy, leaving the start of the feed visible. The reference uses bolder photo-led cards, custom illustration weight and different gradients. The standard fixture also exercises rows without photos. |
| Chat list, RU light, 390 × 780 | [Before][chat-before] · [Current][chat] · [16](../boards/16-chats.webp) · [personal dialog][dialog] | Rows are denser, with separate unread counts and inline timestamps. The fixture adds a third row and uses generated avatars. The current dialog uses the actual reply, attachment and composer UI. At 200% on a narrow screen, selected titles and previews wrap or truncate. |
| Meeting form, EN light, 390 × 900 | [Before][meeting-before] · [Current][meeting] · [RU variant][meeting-ru] · [12](../boards/12-agreement.webp) | Place, date, time and campus time zone are individually visible. The English pair exercises an existing proposal. The reference thumbnail and map actions differ from the supported controls. Dedicated large-text fixtures capture the heading and scrolled action area. |
| Settings, RU light, 390 × 844 | [Before][settings-before] · [Current][settings] · [20](../boards/20-settings.webp) | Compact grouped rows expose privacy, account and consent actions. The current header and icon treatment use shared components, and sign-out and deletion are separate actions. |
| Inbox, RU light, 390 × 844 | [Before][inbox-before] · [Current][inbox] · [22](../boards/22-notifications.webp) | The live offer has a distinct action and importance treatment, and grouped messages and read entries stay compact. The fixture mix changed; the board shows different categories and navigation. |
| Details, navigation and sensitive flows | [Item detail](../reviews/397-giveaway.webp) · [Navigation](../reviews/522-navigation-light.webp) · [QR](../reviews/402-meeting.webp) · [Offline](../reviews/402-offline.webp) · [Dispute](../reviews/286/resolved.webp) | Historical PR renderings cover layouts with state and role variants absent from current PNG baselines. QR imagery is obscured. Current widget checks cover behavior where dedicated visual baselines are absent. |

## Coverage matrix

Paths in the fixture column are relative to `app/test`. Android listings
and sign-in are the real-API jobs in [Android acceptance][android-ci].
Sign-in uses Mailpit with the API and worker. Listing jobs use the test
API and PostgreSQL/Redis, with RustFS where photos apply. The listing
photo journey uploads and reads a photo across accounts using a test
picker. It covers listing photos. Chat photos have separate fixture coverage.

| Registry families | CI fixtures and regressions | Real-API Android journey or remaining device scope |
| --- | --- | --- |
| A01–A08 · Sign-in, onboarding, consent, update | `features/access/access_flow_golden_test.dart`, `features/auth/cold_sign_in_test.dart`, `features/consents/consents_test.dart`, `features/consents/consent_history_test.dart` | `sign_in_test.dart` covers registration, profile, token refresh and sign-out. Existing-session consent replay, document navigation and unsupported version are fixture checks. |
| A09–A12 · Account access, annual status, affiliation and headman | `features/account_restriction/blocked_account_test.dart`, `features/profile/annual_status_test.dart`, `features/affiliations/affiliation_widget_test.dart` | Native scan and role changes are pending device checks. |
| H01–H04, L01, E01–E07 · Discovery, listing details and editors | `features/listings/discovery_golden_test.dart`, `item_editor_golden_test.dart`, `listing_editor_golden_test.dart`, `service_listing_golden_test.dart` in Listings; `core/router/app_shell_test.dart` | `giveaway_test.dart`, `exchange_test.dart`, `help_test.dart`, `event_test.dart`, `purchase_test.dart`, `photo_test.dart`. Loan, skill and headman publication variants have fixture coverage and remain in the manual run. |
| M01–M10 · My tasks, timeline, meetings, queue, attendance and purchase payment | `features/listings/interaction_redesign_golden_test.dart`, `waitlist_test.dart`, `attendance_widget_test.dart`, `purchase_payment_widget_test.dart` in Listings | Event integration fills a seat and queues another user. Purchase integration exercises collection, payment and pickup. Verify timed offer handoff and attendance at the stand. |
| Q01–Q04 · Online and offline QR and manual fallback | `features/qr/qr_widget_test.dart`, `loan_qr_widget_test.dart`, `offline_qr_widget_test.dart`, `offline_qr_queue_test.dart`, `confirmation_code_test.dart`, `confirmation_privacy_test.dart` in QR | Physical camera, permission recovery, reconnect and secure-window behavior are pending. |
| C01–C04 · Chats, search, conversation and assistant | `features/chat/chat_list_redesign_test.dart`, `conversation_view_test.dart`, `chat_queue_test.dart`, `chat_photo_draft_test.dart`, `chat_photo_uploader_test.dart` in Chat; `features/assistant/assistant_test.dart` | Native chat picker, offline send and reconnect between participants are pending. |
| P01–P11 · Profiles, policies, settings, sessions and data rights | `features/profile/profile_golden_test.dart`, `features/settings/settings_golden_test.dart`, `settings_repository_test.dart` in Settings, `features/sessions/devices_test.dart`, `features/data_exports/data_exports_widget_test.dart`, `features/account_deletion/account_deletion_test.dart` | Sign-in exercises token refresh. Remote session revocation, consent history and independent palette/brightness across a process restart are pending on device. |
| N01–N02 · Notifications and preferences | `features/notifications/notifications_golden_test.dart`, `notification_settings_widget_test.dart` in Notifications | Native notification permissions and tap-through are pending. |
| R01–R02, X01–X04 · Reviews, moderation and restricted accounts | `features/reviews/review_golden_test.dart`, `features/complaints/complaints_widget_test.dart`, `features/disputes/dispute_widget_test.dart`, `features/appeals/appeal_widget_test.dart`, `features/account_restriction/blocked_account_test.dart` | Review and moderation evidence uses fixtures and the archived comparison captures. |
| Shared controls, focus, themes and motion | `core/design_system/controls_golden_test.dart`, `adaptive_a11y_test.dart`, `theme_test.dart`, `motion_test.dart` in Design System; `core/router/app_shell_test.dart` | Flutter semantics, simulated insets and contrast assertions cover tested states. TalkBack, physical input and motion profiling are pending. |

## Physical Android acceptance

- [ ] Install the candidate APK configured for the test stand. Use
  synthetic accounts and a second client for two-party workflows. The
  API URL is compiled into the APK. Use a build with the stand URL set
  through `CAMPUS_API_URL` or forward the API over USB for a build
  using `localhost:8000`. Log
  device model, Android release and SDK, APK build/SHA, locale, system
  font scale, viewport, palette, brightness and reduced-motion setting.
- [ ] Start with sign-in and an incorrect code, onboarding, the consent
  gate and a return to the original route. Follow Home and the five
  discovery tiles. Exercise giveaway, exchange and loan; skill and
  help; event and attendance; and purchase payment/pickup. Verify
  headman publication with the eligible role. Fill an event, join its
  queue on the second account and accept an offer from the notification.
- [ ] Show and scan a meeting QR. Deny and restore camera permission,
  return from Android settings, and repeat around background/resume.
  Verify the manual six-digit fallback, action before sending and the
  offline pending-to-confirmed transition after reconnect. Verify
  Android screenshot, recording and recent-app preview protection for
  QR, manual codes and the camera view. Mask sensitive areas in reports.
- [ ] Send and retry a chat photo, then verify receipt on the other
  account. Open consent history, revoke the other session and check
  the resulting state there. Select a palette and brightness
  independently, restart the app and verify both choices persist.
- [ ] With TalkBack, check focus order, labels, actions, error and
  status announcements. Repeat the key routes with a physical
  keyboard and mouse using Tab, Shift+Tab, Enter, Back and pointer
  focus. Check that focus returns after sheets and dialogs, and that
  field errors and primary actions stay reachable at 200% font with
  the IME open. Sample both locales, each palette in light and dark,
  compact portrait and short landscape using the
  [adaptive conditions](adaptive-accessibility.md#test-conditions).
- [ ] Record the normal and reduced-motion profile with the
  [motion harness](../../foundation/motion.md#reproducible-profile).
  Attach the `MOTION_PROFILE_JSON` output and record visible results
  when changing discovery content, opening and closing Create,
  navigating to detail and opening chat. Record build/raster p95,
  frames over budget, and any focus loss or delay in the final state.

Keep the device outcomes, sanitized screenshots and motion profile
with the acceptance evidence in #373.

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
