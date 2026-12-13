import 'package:flutter/widgets.dart' hide Visibility;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show BackButton, CallbackShortcuts;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/account_deletion/presentation/account_deletion_screen.dart';
import '../../features/account_emails/presentation/account_emails_screen.dart';
import '../../features/account_restriction/application/account_restriction_check.dart';
import '../../features/account_restriction/presentation/blocked_account_screen.dart';
import '../../features/affiliations/presentation/affiliation_screen.dart';
import '../../features/affiliations/presentation/headman_roster_screen.dart';
import '../../features/affiliations/presentation/headman_scan_screen.dart';
import '../../features/appeals/presentation/appeals_screen.dart';
import '../../features/assistant/presentation/assistant_bookmarks.dart';
import '../../features/assistant/presentation/assistant_context.dart';
import '../../features/assistant/presentation/assistant_screen.dart';
import '../../features/assistant/presentation/assistant_temporary.dart';
import '../../features/auth/application/sign_in_flow.dart';
import '../../features/auth/presentation/sign_in_code_screen.dart';
import '../../features/auth/presentation/sign_in_email_screen.dart';
import '../../features/auth/presentation/sign_in_name_screen.dart';
import '../../features/booking/presentation/booking_screens.dart';
import '../../features/booking/presentation/resource_management_screen.dart';
import '../../features/calendar/presentation/calendar_subscription_screen.dart';
import '../../features/campus_reference/reference_screen.dart';
import '../../features/chat/presentation/chat_screen.dart';
import '../../features/chat/presentation/chat_search_screen.dart';
import '../../features/chat/presentation/chats_screen.dart';
import '../../features/communities/community_screens.dart';
import '../../features/communities/subscription_feed_screen.dart';
import '../../features/complaints/presentation/complaints_screen.dart';
import '../../features/consents/presentation/consents_screen.dart';
import '../../features/data_exports/presentation/data_exports_screen.dart';
import '../../features/disputes/presentation/dispute_screen.dart';
import '../../features/forum/forum_screens.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/listings/application/assistant_listing_seed.dart';
import '../../features/listings/presentation/attendance_screen.dart';
import '../../features/listings/presentation/create_lost_and_found_screen.dart';
import '../../features/listings/presentation/event_no_show_screen.dart';
import '../../features/listings/presentation/event_screen.dart';
import '../../features/listings/presentation/help_screen.dart';
import '../../features/listings/presentation/interaction_timeline_screen.dart';
import '../../features/listings/presentation/listings_screens.dart';
import '../../features/listings/presentation/meeting_screen.dart';
import '../../features/listings/presentation/my_screens.dart';
import '../../features/listings/presentation/no_meeting_screen.dart';
import '../../features/listings/presentation/no_show_screen.dart';
import '../../features/listings/presentation/place_offer_screen.dart';
import '../../features/listings/presentation/publication_screen.dart';
import '../../features/listings/presentation/purchase_payment.dart';
import '../../features/listings/presentation/purchase_screen.dart';
import '../../features/listings/presentation/saved_searches_screen.dart';
import '../../features/listings/presentation/skill_screen.dart';
import '../../features/notifications/presentation/muted_chats_screen.dart';
import '../../features/notifications/presentation/notification_settings_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/notifications/presentation/weekly_digest_screen.dart';
import '../../features/privacy/presentation/blocked_users_screen.dart';
import '../../features/privacy/presentation/message_policy_screen.dart';
import '../../features/profile/application/my_profile.dart';
import '../../features/profile/presentation/annual_status_screen.dart';
import '../../features/profile/presentation/profile_form_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/profile/presentation/profile_steps.dart';
import '../../features/public_profile/presentation/details_policy_screen.dart';
import '../../features/public_profile/presentation/public_profile_screen.dart';
import '../../features/qr/domain/qr_availability.dart';
import '../../features/qr/presentation/confirmation_code_screen.dart';
import '../../features/qr/presentation/qr_presenter_screen.dart';
import '../../features/qr/presentation/qr_scanner_screen.dart';
import '../../features/reviews/presentation/profile_reviews_screen.dart';
import '../../features/reviews/presentation/review_screen.dart';
import '../../features/sessions/presentation/devices_screen.dart';
import '../../features/settings/presentation/keyboard_help_screen.dart';
import '../../features/settings/presentation/settings_preference_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/skill_matches/presentation/skill_matches_screen.dart';
import '../../features/update/presentation/update_required_screen.dart';
import '../api/api_client.dart'
    show
        AnnualStatusConfirmation,
        AppealTarget,
        AreaKind,
        AssistantBookmarkPart,
        AssistantMessagePart,
        DisputeDetailOut,
        Visibility;
import '../api/client_update.dart';
import '../auth/account_restriction.dart';
import '../auth/auth_session.dart';
import '../design_system/motion/campus_motion.dart';
import '../l10n/l10n.dart';
import '../telegram/telegram_mini_app.dart';
import 'adaptive_panes.dart';
import 'app_shell.dart';
import 'campus_shortcuts.dart';
import 'deferred_location.dart';
import 'destinations.dart';
import 'listing_links.dart';
import 'notification_route.dart';

part 'app_router.g.dart';

/// Route locations of the app.
abstract final class AppRoutes {
  static const home = CampusDestination.homeLocation;
  static const tasks = CampusDestination.tasksLocation;
  static const things = '/things';

  static String thingsOf(Visibility area) => area == Visibility.city
      ? things
      : Uri(path: things, queryParameters: {'area': area.toJson()}).toString();
  static const ownListings = '$tasks?tab=own';
  static const favorites = '/favorites';
  static const savedSearches = '/saved-searches';
  static const _savedSearchPath = '$savedSearches/:id';

  static String savedSearchOf(String id) =>
      '$savedSearches/${Uri.encodeComponent(id)}';
  static const skillMatches = '/skill-matches';
  static const resources = '/resources';
  static const managedResources = '/my/resources';
  static const myResourceBookings = '/my/resource-bookings';
  static const _resourcePath = '$resources/:resourceId';

  static String resourceOf(String resourceId, {DateTime? at}) => Uri(
    pathSegments: ['', 'resources', resourceId],
    queryParameters: at == null ? null : {'at': at.toUtc().toIso8601String()},
  ).toString();
  static const settings = '/settings';
  static const calendarSubscription = '/settings/calendar';
  static const dataExports = '/settings/data-exports';
  static const blockedDataExports = '/account-blocked/data-exports';
  static const complaints = '/profile/complaints';
  static const pageSubscriptions = '/profile/subscriptions';
  static const subscriptionFeed = '$pageSubscriptions/feed';
  static String communityPageOf(String id) =>
      '$communityPath/${Uri.encodeComponent(id)}';
  static const appearance = '/settings/appearance';
  static const settingsLanguage = '/settings/language';
  static const keyboardHelp = '/settings/keyboard';
  static const devices = '/settings/devices';
  static const consents = '/settings/consents';
  static const notificationSettings = '/settings/notifications';
  static const mutedChats = '$notificationSettings/muted-chats';
  static const updateRequired = '/update-required';
  static const appeals = '/appeals';
  static const _appealDecisionPath = '$appeals/decisions/:decisionId';
  static const _appealPath = '$appeals/:appealId';

  static String appealsFor(
    AppealTarget target, {
    String? objectId,
    String? caseId,
  }) => Uri(
    path: appeals,
    queryParameters: {
      'target': target.toJson(),
      'object': ?objectId,
      'case': ?caseId,
    },
  ).toString();

  static String appealsDecisionOf(String decisionId) =>
      '$appeals/decisions/${Uri.encodeComponent(decisionId)}';

  static String appealOf(String appealId) =>
      '$appeals/${Uri.encodeComponent(appealId)}';

  static const accountBlocked = '/account-blocked';
  static const blockedAccountDeletion = '/account-blocked/deletion';
  static const accountDeletion = '/settings/account-deletion';
  static const sessionLoading = '/session-loading';
  static const signIn = '/sign-in';
  static const signInCode = '/sign-in/code';
  static const signInName = '/sign-in/name';
  static const profile = CampusDestination.profileLocation;
  static const profileEdit = '/profile/edit';
  static const affiliationPath =
      '/profile/affiliations/:kind(dormitory|faculty)';
  static const affiliationScan = '/profile/affiliation-scan';
  static const affiliationRoster = '/profile/affiliation-members';

  static String affiliationOf(AreaKind kind) =>
      '/profile/affiliations/${kind.toJson()}';
  static String affiliationCodeOf(AreaKind kind) =>
      '${affiliationOf(kind)}/code';
  static const profileEmails = '/profile/emails';
  static const annualStatus = '/profile/annual-status';
  static const profileSkills = '/profile/skills';
  static const messagePolicy = '/profile/message-policy';
  static const blockedUsers = '/profile/blocked';
  static const detailsPolicy = '/profile/details-privacy';
  static const notifications = '/notifications';
  static const weeklyDigestPath = '/digest/:digestId';

  static String weeklyDigestOf(String digestId) =>
      '/digest/${Uri.encodeComponent(digestId)}';
  static const chats = CampusDestination.chatsLocation;
  static const chatSearch = '/chats/search';
  static const assistant = assistantContextPath;
  static const temporaryAssistant = '/chats/assistant-temporary';
  static const assistantSaved = '/chats/assistant-saved';

  static String assistantFor(
    String? conversationId, {
    String? turnId,
    AssistantBookmarkPart? part,
  }) => conversationId == null
      ? assistant
      : Uri(
          path: assistant,
          queryParameters: {
            'conversation': conversationId,
            if (turnId != null && part != null) ...{
              'origin': turnId,
              'part': part.toJson(),
            },
          },
        ).toString();
  static const chatPath = '/chats/:chatId';

  /// The dialog with [chatId], optionally opened at a message sequence.
  static String chatOf(String chatId, {int? messageSequence}) {
    final path = '/chats/${Uri.encodeComponent(chatId)}';
    return messageSequence == null ? path : '$path?message=$messageSequence';
  }

  static String chatNotificationSettingsOf(String chatId) =>
      '${chatOf(chatId)}/notification-settings';

  /// The place offer opened by a notification; the path keeps the listing id.
  static const placeOfferPath = '/offers/:listingId';

  /// Another user's public profile.
  static const userProfilePath = '/users/:userId';

  /// The public profile of [userId].
  static String userProfileOf(String userId) =>
      '/users/${Uri.encodeComponent(userId)}';

  /// The published reviews about a user.
  static const userReviewsPath = '/users/:userId/reviews';

  /// The published reviews about [userId].
  static String disputeOf(String id) => '/disputes/${Uri.encodeComponent(id)}';

  static String userReviewsOf(String userId) =>
      '/users/${Uri.encodeComponent(userId)}/reviews';

  /// Location of the place offer of [listingId].
  static String placeOfferOf(
    String listingId, {
    String? entryId,
    String? revision,
    DateTime? expiresAt,
  }) => Uri(
    pathSegments: ['', 'offers', listingId],
    queryParameters: entryId == null
        ? null
        : {
            'entry': entryId,
            'revision': ?revision,
            'expires': ?expiresAt?.toIso8601String(),
          },
  ).toString();

  /// Filling in the profile after the first sign-in.
  static const profileSetup = '/welcome';

  /// Optional steps after the profile is filled in: photo, then skills.
  static const profileSetupPhoto = '/welcome/photo';
  static const profileSetupSkills = '/welcome/skills';
}

@Riverpod(keepAlive: true)
GoRouter appRouter(Ref ref) {
  final deferred = DeferredLocation();
  final rootNavigator = GlobalKey<NavigatorState>();
  final startParameter = ref.read(telegramMiniAppProvider)?.startParameter;
  final launch =
      telegramNotificationLocation(startParameter) ??
      ListingLinks.fromTelegram(startParameter);
  final platformPath = Uri.parse(
    WidgetsBinding.instance.platformDispatcher.defaultRouteName,
  ).path;
  final useLaunch =
      launch != null && (platformPath == '/' || platformPath.isEmpty);
  final temporaryAssistantObserver = RouteObserver<ModalRoute<dynamic>>();
  final router = GoRouter(
    navigatorKey: rootNavigator,
    observers: [temporaryAssistantObserver],
    initialLocation: useLaunch ? launch : AppRoutes.home,
    overridePlatformDefaultLocation: useLaunch,
    redirect: (context, state) => _redirect(ref, state, deferred),
    routes: [
      _campusShell(rootNavigator, temporaryAssistantObserver),
      GoRoute(
        path: '/giveaway/new',
        builder: (context, state) => CreateListingScreen(
          assistantDraftId: AssistantListingSeed.idFrom(state.uri),
          assistantPreview: AssistantListingSeed.previewFrom(
            state.uri,
            state.extra,
            'giveaway',
          ),
        ),
      ),
      GoRoute(
        path: '/exchange/new',
        builder: (context, state) =>
            const CreateListingScreen(kind: 'exchange'),
      ),
      GoRoute(
        path: '/loan/new',
        builder: (context, state) => const CreateListingScreen(kind: 'loan'),
      ),
      GoRoute(
        path: '/publication/new',
        builder: (context, state) => const CreatePublicationScreen(),
      ),
      GoRoute(
        path: '/event/new',
        builder: (context, state) =>
            EventCreateRoute(clubPageId: state.uri.queryParameters['club']),
      ),
      GoRoute(
        path: '/ride/new',
        builder: (context, state) => const EventCreateRoute(ride: true),
      ),
      GoRoute(
        path: '/event/:id/edit',
        builder: (context, state) =>
            EventEditScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/event/:id/attendance',
        builder: (context, state) =>
            EventAttendanceScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/event/:id/no-show',
        builder: (context, state) =>
            EventNoShowScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/skills/new',
        builder: (context, state) => const CreateSkillScreen(),
      ),
      GoRoute(
        path: '/help/new',
        builder: (context, state) => CreateHelpScreen(
          assistantDraftId: AssistantListingSeed.idFrom(state.uri),
          assistantPreview: AssistantListingSeed.previewFrom(
            state.uri,
            state.extra,
            'help',
          ),
        ),
      ),
      GoRoute(
        path: '/lost-and-found/new',
        builder: (context, state) => const LostAndFoundCreateRoute(),
      ),
      GoRoute(
        path: '/purchase/new',
        builder: (context, state) => const CreatePurchaseScreen(),
      ),

      GoRoute(
        path: AppRoutes.resources,
        builder: (context, state) => const BookingResourcesScreen(),
      ),
      GoRoute(
        path: AppRoutes._resourcePath,
        builder: (context, state) => ResourceSlotsScreen(
          resourceId: state.pathParameters['resourceId']!,
          at: DateTime.tryParse(state.uri.queryParameters['at'] ?? ''),
        ),
      ),
      GoRoute(
        path: AppRoutes.managedResources,
        builder: (context, state) => const ResourceManagementScreen(),
      ),
      GoRoute(
        path: AppRoutes.myResourceBookings,
        builder: (context, state) => const MyResourceBookingsScreen(),
      ),
      GoRoute(
        path: AppRoutes.savedSearches,
        builder: (context, state) => const SavedSearchesScreen(),
      ),
      GoRoute(
        path: AppRoutes._savedSearchPath,
        builder: (context, state) =>
            SavedSearchFeedScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.favorites,
        builder: (context, state) => const FavoritesScreen(),
      ),
      GoRoute(
        path: AppRoutes.placeOfferPath,
        builder: (context, state) => PlaceOfferScreen(
          listingId: state.pathParameters['listingId']!,
          entryId: state.uri.queryParameters['entry'],
          revision: state.uri.queryParameters['revision'],
          expiresAt: DateTime.tryParse(
            state.uri.queryParameters['expires'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.profileSetup,
        builder: (context, state) => const ProfileFormScreen(onboarding: true),
      ),
      // Not nested under the form: there is no way back to it.
      GoRoute(
        path: AppRoutes.profileSetupPhoto,
        builder: (context, state) => const ProfilePhotoStepScreen(),
      ),
      GoRoute(
        path: AppRoutes.profileSetupSkills,
        builder: (context, state) => const ProfileSkillsStepScreen(),
      ),
      GoRoute(
        path: AppRoutes.affiliationPath,
        builder: (context, state) => AffiliationScreen(
          kind: AreaKind.fromJson(state.pathParameters['kind']),
        ),
        routes: [
          GoRoute(
            path: 'code',
            builder: (context, state) => AffiliationCodeScreen(
              kind: AreaKind.fromJson(state.pathParameters['kind']),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.affiliationScan,
        builder: (context, state) => const HeadmanScanScreen(),
      ),
      GoRoute(
        path: AppRoutes.affiliationRoster,
        builder: (context, state) => const HeadmanRosterScreen(),
      ),
      GoRoute(
        path: '/disputes/:id',
        builder: (context, state) => DisputeScreen(
          id: state.pathParameters['id']!,
          opened: state.extra is DisputeDetailOut
              ? state.extra as DisputeDetailOut
              : null,
        ),
      ),
      GoRoute(
        path: AppRoutes.complaints,
        builder: (context, state) => const ComplaintsScreen(),
      ),
      GoRoute(
        path: AppRoutes.annualStatus,
        builder: (context, state) => const AnnualStatusScreen(),
      ),
      GoRoute(
        path: AppRoutes.profileEmails,
        builder: (context, state) => const AccountEmailsScreen(),
      ),
      GoRoute(
        path: AppRoutes.notifications,
        builder: (context, state) => NotificationsScreen(
          notificationId: notificationLinkId(state.uri.queryParameters['open']),
        ),
      ),
      GoRoute(
        path: AppRoutes.weeklyDigestPath,
        builder: (context, state) =>
            WeeklyDigestScreen(id: state.pathParameters['digestId']!),
      ),
      GoRoute(
        path: AppRoutes.skillMatches,
        builder: (context, state) => const SkillMatchesScreen(),
      ),
      GoRoute(
        path: campusReferencePath,
        builder: (context, state) => const CampusReferenceScreen(),
        routes: [
          GoRoute(
            path: 'fragments/:id',
            builder: (context, state) =>
                ReferenceFragmentScreen(id: state.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: forumPath,
        builder: (context, state) => const ForumScreen(),
        routes: [
          GoRoute(
            path: 'sections/:id',
            builder: (context, state) =>
                ForumSectionScreen(id: state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'topics/:id',
            builder: (context, state) =>
                ForumTopicScreen(id: state.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: clubCatalogPath,
        builder: (context, state) => const ClubCatalogScreen(),
      ),
      GoRoute(
        path: AppRoutes.pageSubscriptions,
        builder: (context, state) => const MyPageSubscriptionsScreen(),
        routes: [
          GoRoute(
            path: 'feed',
            builder: (context, state) => const SubscriptionFeedScreen(),
          ),
        ],
      ),
      GoRoute(
        path: communityPath,
        builder: (context, state) => const CommunitiesScreen(),
        routes: [
          GoRoute(
            path: ':id',
            builder: (context, state) =>
                CommunityScreen(id: state.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.userProfilePath,
        builder: (context, state) =>
            PublicProfileScreen(userId: state.pathParameters['userId']!),
      ),
      GoRoute(
        path: AppRoutes.userReviewsPath,
        builder: (context, state) =>
            ProfileReviewsScreen(userId: state.pathParameters['userId']!),
      ),
      GoRoute(
        path: AppRoutes.signIn,
        builder: (context, state) => const SignInEmailScreen(),
        routes: [
          GoRoute(
            path: AppRoutes.signInCode.split('/').last,
            builder: (context, state) => const SignInCodeScreen(),
          ),
          GoRoute(
            path: AppRoutes.signInName.split('/').last,
            builder: (context, state) => const SignInNameScreen(),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.appeals,
        builder: (context, state) {
          final query = state.uri.queryParameters;
          final filter = (
            target: query['target'] == null
                ? null
                : AppealTarget.fromJson(query['target']),
            objectId: query['object'],
            caseId: query['case'],
          );
          return AppealsScreen(key: ValueKey(filter), filter: filter);
        },
      ),
      GoRoute(
        path: AppRoutes._appealDecisionPath,
        builder: (context, state) =>
            AppealSourceScreen(id: state.pathParameters['decisionId']!),
      ),
      GoRoute(
        path: AppRoutes._appealPath,
        builder: (context, state) =>
            AppealScreen(id: state.pathParameters['appealId']!),
      ),
      GoRoute(
        path: AppRoutes.accountBlocked,
        builder: (context, state) => const BlockedAccountScreen(),
        routes: [
          GoRoute(
            path: 'data-exports',
            builder: (context, state) => const DataExportsScreen(),
          ),
          GoRoute(
            path: 'deletion',
            builder: (context, state) => const AccountDeletionScreen(),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.sessionLoading,
        builder: (context, state) => const AccountAccessLoadingScreen(),
      ),
      GoRoute(
        path: AppRoutes.updateRequired,
        builder: (context, state) => const UpdateRequiredScreen(),
      ),
    ],
  );
  ref
    ..listen(
      clientUpdateRequiredProvider.select((update) => update != null),
      (_, _) => router.refresh(),
    )
    ..listen(authStatusProvider, (previous, next) {
      if (previous?.value == AuthenticationStatus.authenticated &&
          next.value == AuthenticationStatus.unauthenticated) {
        deferred.take();
        router.go(
          ref.read(revokedAccountRestrictionProvider) == null
              ? AppRoutes.signIn
              : AppRoutes.accountBlocked,
        );
      } else {
        if (next.value == AuthenticationStatus.authenticated &&
            previous?.value != AuthenticationStatus.authenticated) {
          ref.read(revokedAccountRestrictionProvider.notifier).update(null);
        }
        router.refresh();
      }
    })
    ..listen(revokedAccountRestrictionProvider, (_, _) => router.refresh())
    ..listen(accountRestrictionProvider.select((value) => value != null), (
      _,
      restricted,
    ) {
      if (restricted &&
          ref.read(authStatusProvider).value ==
              AuthenticationStatus.authenticated) {
        deferred.take();
        router.go(AppRoutes.accountBlocked);
      } else {
        router.refresh();
      }
    })
    ..listen(
      accountRestrictionCheckProvider.select(
        (check) => check.requiresVerification,
      ),
      (_, requiresVerification) {
        if (requiresVerification &&
            ref.read(authStatusProvider).value ==
                AuthenticationStatus.authenticated) {
          deferred.take();
          router.go(AppRoutes.accountBlocked);
        } else {
          router.refresh();
        }
      },
    )
    // Only whether the profile is filled in matters to the routes; a
    // refresh on every change would undo a pop after saving an edit.
    ..listen(
      myProfileProvider.select((profile) => profile.value?.profileComplete),
      (_, _) => router.refresh(),
    )
    ..onDispose(router.dispose);
  return router;
}

ShellRoute _campusShell(
  GlobalKey<NavigatorState> rootNavigator,
  RouteObserver<ModalRoute<dynamic>> temporaryAssistantObserver,
) {
  final branchShell = GlobalKey<StatefulNavigationShellState>();
  return ShellRoute(
    builder: (context, state, child) {
      final path = state.uri.path;
      final catalog = path == AppRoutes.things || path.startsWith('/listings/');
      final destination = CampusDestination.values.firstWhere(
        (item) => path == item.location || path.startsWith('${item.location}/'),
        orElse: () => CampusDestination.home,
      );
      return Consumer(
        builder: (context, ref, _) {
          final confirmation = ref.watch(
            myProfileProvider.select(
              (profile) => profile.value?.annualStatusConfirmation,
            ),
          );
          return AppShell(
            content: child,
            destination: destination,
            catalog: catalog,
            onSelect: (index) {
              final selected = CampusDestination.values[index];
              final shell = branchShell.currentState;
              if (shell == null ||
                  (catalog && selected == CampusDestination.home)) {
                context.go(selected.location);
              } else {
                shell.goBranch(index);
              }
            },
            banner: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AccountDeletionBanner(),
                if (confirmation is AnnualStatusConfirmation)
                  SafeArea(
                    bottom: false,
                    child: AnnualStatusBanner(confirmation: confirmation),
                  ),
              ],
            ),
          );
        },
      );
    },
    routes: [
      StatefulShellRoute(
        key: branchShell,
        branches: [
          for (final destination in CampusDestination.values)
            StatefulShellBranch(
              routes: [
                _branchRoute(
                  destination,
                  rootNavigator,
                  temporaryAssistantObserver,
                ),
              ],
            ),
        ],
        builder: (context, state, shell) => shell,
        navigatorContainerBuilder: (context, shell, children) => Stack(
          fit: StackFit.expand,
          children: [
            for (var index = 0; index < children.length; index++)
              Offstage(
                offstage: index != shell.currentIndex,
                child: ExcludeFocus(
                  excluding: index != shell.currentIndex,
                  child: CampusMotionVisibility(
                    active: index == shell.currentIndex,
                    child: children[index],
                  ),
                ),
              ),
          ],
        ),
      ),
      ShellRoute(
        builder: (context, state, detail) {
          final inCatalog = state.uri.path == AppRoutes.things;
          final area = switch (state.uri.queryParameters['area']) {
            'faculty' => Visibility.faculty,
            'dormitory' => Visibility.dormitory,
            _ => Visibility.city,
          };
          return AdaptivePanes(
            hasDetail: !inCatalog,
            list: HomeScreen(
              items: true,
              initialArea: inCatalog ? area : null,
              leading: inCatalog
                  ? BackButton(
                      onPressed: () => context.canPop()
                          ? context.pop()
                          : context.go(AppRoutes.home),
                    )
                  : null,
            ),
            detail: detail,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.things,
            builder: (context, state) =>
                PanePrompt(context.l10n.listingPanePrompt),
          ),
          GoRoute(
            path: ListingLinks.route,
            builder: (context, state) => ListingScreen(
              key: ValueKey(state.pathParameters['id']),
              id: state.pathParameters['id']!,
            ),
            routes: [
              GoRoute(
                parentNavigatorKey: rootNavigator,
                path: 'purchase-payment',
                builder: (context, state) => PurchasePaymentScreen(
                  listingId: state.pathParameters['id']!,
                  shareId: state.uri.queryParameters['share'],
                ),
              ),
              GoRoute(
                parentNavigatorKey: rootNavigator,
                path: 'interactions/:interactionId',
                builder: (context, state) => InteractionTimelineScreen(
                  listingId: state.pathParameters['id']!,
                  interactionId: state.pathParameters['interactionId']!,
                  participantName: state.extra is String
                      ? state.extra! as String
                      : null,
                ),
                routes: [
                  GoRoute(
                    parentNavigatorKey: rootNavigator,
                    path: 'meeting',
                    builder: (context, state) => MeetingScreen(
                      listingId: state.pathParameters['id']!,
                      interactionId: state.pathParameters['interactionId']!,
                    ),
                  ),
                  GoRoute(
                    parentNavigatorKey: rootNavigator,
                    path: 'no-meeting',
                    builder: (context, state) => NoMeetingScreen(
                      listingId: state.pathParameters['id']!,
                      interactionId: state.pathParameters['interactionId']!,
                    ),
                  ),
                  for (final (step, action) in [
                    ('meeting', QrAction.completion),
                    ('handover', QrAction.loanHandover),
                    ('return', QrAction.loanReturn),
                  ])
                    for (final (mode, presenting) in [
                      ('show', true),
                      ('enter', false),
                    ])
                      GoRoute(
                        parentNavigatorKey: rootNavigator,
                        path: 'code/$step/$mode',
                        builder: (context, state) => ConfirmationCodeScreen(
                          flow: (
                            listingId: state.pathParameters['id']!,
                            interactionId:
                                state.pathParameters['interactionId']!,
                            action: action,
                            presenting: presenting,
                          ),
                        ),
                      ),
                  GoRoute(
                    parentNavigatorKey: rootNavigator,
                    path: 'qr',
                    builder: (context, state) => QrPresenterScreen(
                      listingId: state.pathParameters['id']!,
                      interactionId: state.pathParameters['interactionId']!,
                    ),
                    routes: [
                      GoRoute(
                        parentNavigatorKey: rootNavigator,
                        path: 'scan',
                        builder: (context, state) => QrScannerScreen(
                          listingId: state.pathParameters['id']!,
                          interactionId: state.pathParameters['interactionId']!,
                        ),
                      ),
                      GoRoute(
                        parentNavigatorKey: rootNavigator,
                        path: 'handover',
                        builder: (context, state) => QrPresenterScreen(
                          listingId: state.pathParameters['id']!,
                          interactionId: state.pathParameters['interactionId']!,
                          action: QrAction.loanHandover,
                        ),
                        routes: [
                          GoRoute(
                            parentNavigatorKey: rootNavigator,
                            path: 'scan',
                            builder: (context, state) => QrScannerScreen(
                              listingId: state.pathParameters['id']!,
                              interactionId:
                                  state.pathParameters['interactionId']!,
                              action: QrAction.loanHandover,
                            ),
                          ),
                        ],
                      ),
                      GoRoute(
                        parentNavigatorKey: rootNavigator,
                        path: 'return',
                        builder: (context, state) => QrPresenterScreen(
                          listingId: state.pathParameters['id']!,
                          interactionId: state.pathParameters['interactionId']!,
                          action: QrAction.loanReturn,
                        ),
                        routes: [
                          GoRoute(
                            parentNavigatorKey: rootNavigator,
                            path: 'scan',
                            builder: (context, state) => QrScannerScreen(
                              listingId: state.pathParameters['id']!,
                              interactionId:
                                  state.pathParameters['interactionId']!,
                              action: QrAction.loanReturn,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(
                    parentNavigatorKey: rootNavigator,
                    path: 'no-show',
                    builder: (context, state) => NoShowScreen(
                      listingId: state.pathParameters['id']!,
                      interactionId: state.pathParameters['interactionId']!,
                      otherName: state.extra is String
                          ? state.extra! as String
                          : null,
                    ),
                  ),
                  GoRoute(
                    parentNavigatorKey: rootNavigator,
                    path: 'review',
                    builder: (context, state) => ReviewScreen(
                      listingId: state.pathParameters['id']!,
                      interactionId: state.pathParameters['interactionId']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

GoRoute _branchRoute(
  CampusDestination destination,
  GlobalKey<NavigatorState> rootNavigator,
  RouteObserver<ModalRoute<dynamic>> temporaryAssistantObserver,
) => switch (destination) {
  CampusDestination.home => GoRoute(
    path: destination.location,
    builder: (context, state) => const HomeScreen(),
    routes: [
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: AppRoutes.settings.substring(1),
        builder: (context, state) => const SettingsScreen(),
        routes: [
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'account-deletion',
            builder: (context, state) => const AccountDeletionScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'appearance',
            builder: (context, state) => const SettingsPreferenceScreen(
              preference: SettingsPreference.appearance,
            ),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'language',
            builder: (context, state) => const SettingsPreferenceScreen(
              preference: SettingsPreference.language,
            ),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'keyboard',
            builder: (context, state) => const KeyboardHelpScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'devices',
            builder: (context, state) => const DevicesScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'consents',
            builder: (context, state) => const ConsentsScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'data-exports',
            builder: (context, state) => const DataExportsScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'calendar',
            builder: (context, state) => const CalendarSubscriptionScreen(),
          ),
          GoRoute(
            parentNavigatorKey: rootNavigator,
            path: 'notifications',
            builder: (context, state) => const NotificationSettingsScreen(),
            routes: [
              GoRoute(
                parentNavigatorKey: rootNavigator,
                path: 'muted-chats',
                builder: (context, state) => const MutedChatsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  CampusDestination.tasks => GoRoute(
    path: destination.location,
    builder: (context, state) =>
        MyListingsScreen(showOwn: state.uri.queryParameters['tab'] == 'own'),
  ),
  CampusDestination.chats => GoRoute(
    path: destination.location,
    builder: (context, state) => AdaptivePanes(
      hasDetail: false,
      list: const ChatsScreen(),
      detail: PanePrompt(context.l10n.chatPanePrompt),
    ),
    routes: [
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: 'assistant',
        builder: (context, state) {
          final query = state.uri.queryParameters;
          final conversation = query['conversation'];
          final turnId = query['origin'];
          final part = switch (query['part']) {
            'prompt' => AssistantMessagePart.prompt,
            'answer' => AssistantMessagePart.answer,
            _ => null,
          };
          final origin = conversation != null && turnId != null && part != null
              ? (turnId: turnId, part: part)
              : null;
          return AssistantScreen(
            key: ValueKey((conversation, origin)),
            conversationId: conversation,
            initialContext: readAssistantContext(state.uri),
            initialOrigin: origin,
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: 'assistant-temporary',
        builder: (context, state) =>
            TemporaryAssistantScreen(observer: temporaryAssistantObserver),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: 'assistant-saved',
        builder: (context, state) => AssistantBookmarksScreen(
          openingOwner: state.extra,
          onOpen: (bookmark) => context.push<void>(
            AppRoutes.assistantFor(
              bookmark.conversationId,
              turnId: bookmark.turnId,
              part: bookmark.part,
            ),
          ),
        ),
      ),
      ShellRoute(
        parentNavigatorKey: rootNavigator,
        builder: (context, state, detail) => CallbackShortcuts(
          bindings: {createListingShortcut: () => showCreateActions(context)},
          child: SearchShortcuts(
            onSearch: state.uri.path == AppRoutes.chatSearch
                ? null
                : () => context.push(AppRoutes.chatSearch),
            child: AdaptivePanes(
              hasDetail: true,
              list: ChatsScreen(
                initialScrollOffset: switch (state.extra) {
                  final double offset => offset,
                  _ => 0,
                },
              ),
              detail: detail,
            ),
          ),
        ),
        routes: [
          GoRoute(
            path: 'search',
            builder: (context, state) => const ChatSearchScreen(),
          ),
          GoRoute(
            path: ':chatId',
            builder: (context, state) => ChatScreen(
              key: ValueKey(state.pathParameters['chatId']),
              id: state.pathParameters['chatId']!,
              initialSequence: int.tryParse(
                state.uri.queryParameters['message'] ?? '',
              ),
            ),
            routes: [
              GoRoute(
                parentNavigatorKey: rootNavigator,
                path: 'notification-settings',
                builder: (context, state) => NotificationSettingsScreen(
                  chatId: state.pathParameters['chatId']!,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  CampusDestination.profile => GoRoute(
    path: destination.location,
    builder: (context, state) => const ProfileScreen(),
    routes: [
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: AppRoutes.profileEdit.split('/').last,
        builder: (context, state) => const ProfileFormScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigator,
        path: AppRoutes.profileSkills.split('/').last,
        builder: (context, state) => const SkillsScreen(),
      ),
      GoRoute(
        path: AppRoutes.messagePolicy.split('/').last,
        builder: (context, state) => const MessagePolicyScreen(),
      ),
      GoRoute(
        path: AppRoutes.blockedUsers.split('/').last,
        builder: (context, state) => const BlockedUsersScreen(),
      ),
      GoRoute(
        path: AppRoutes.detailsPolicy.split('/').last,
        builder: (context, state) => const DetailsPolicyScreen(),
      ),
    ],
  ),
};

String? _redirect(Ref ref, GoRouterState state, DeferredLocation deferred) {
  if (state.fullPath == ListingLinks.route && state.uri.hasAuthority) {
    // Android delivers the full URI through Flutter's platform route channel.
    return ListingLinks.fromEnvironment().fromAppLink(state.uri) ??
        AppRoutes.home;
  }
  final location = state.matchedLocation;
  // A rejected version takes precedence over session and profile state.
  if (ref.read(clientUpdateRequiredProvider) != null) {
    return location == AppRoutes.updateRequired
        ? null
        : AppRoutes.updateRequired;
  }
  if (location == AppRoutes.updateRequired) return AppRoutes.home;
  if (ref.read(revokedAccountRestrictionProvider) != null) {
    deferred.take();
    return location == AppRoutes.accountBlocked
        ? null
        : AppRoutes.accountBlocked;
  }
  final signingIn =
      location == AppRoutes.signIn ||
      location.startsWith('${AppRoutes.signIn}/');
  final onboarding =
      location == AppRoutes.profileSetup ||
      location == AppRoutes.profileSetupPhoto ||
      location == AppRoutes.profileSetupSkills;

  void rememberDestination() {
    if (state.error == null &&
        !signingIn &&
        !onboarding &&
        location != AppRoutes.updateRequired &&
        location != AppRoutes.accountBlocked &&
        location != AppRoutes.blockedDataExports &&
        location != AppRoutes.blockedAccountDeletion &&
        location != AppRoutes.sessionLoading &&
        location != AppRoutes.home) {
      deferred.remember(state.uri);
    }
  }

  final auth = ref.read(authStatusProvider);
  switch (auth.value) {
    case AuthenticationStatus.unauthenticated:
      if (!signingIn) {
        rememberDestination();
        return AppRoutes.signIn;
      }
      final draft = ref.read(signInFlowProvider);
      if (location == AppRoutes.signInCode && draft.email == null ||
          location == AppRoutes.signInName && draft.code == null) {
        return AppRoutes.signIn;
      }
    case AuthenticationStatus.authenticated:
      final restricted = ref.read(accountRestrictionProvider) != null;
      final verifying = ref
          .read(accountRestrictionCheckProvider)
          .requiresVerification;
      if (restricted || verifying) {
        final destination = deferred.take();
        if (restricted && !verifying) {
          if (state.error == null && _isRestrictedAccountRoute(location)) {
            return null;
          }
          if (destination != null &&
              _isRestrictedAccountRoute(Uri.parse(destination).path)) {
            return destination;
          }
        }
        return location == AppRoutes.accountBlocked
            ? null
            : AppRoutes.accountBlocked;
      }
      if (location == AppRoutes.accountBlocked) return AppRoutes.home;
      if (location == AppRoutes.blockedDataExports) {
        return AppRoutes.dataExports;
      }
      if (location == AppRoutes.blockedAccountDeletion) {
        return AppRoutes.accountDeletion;
      }
      if (location == AppRoutes.accountDeletion) return null;
      final user = ref.read(myProfileProvider).value;
      if (user == null && state.fullPath == ListingLinks.route) {
        rememberDestination();
        return AppRoutes.home;
      }
      if (user?.profileComplete == false) {
        rememberDestination();
        if (location != AppRoutes.profileSetup) return AppRoutes.profileSetup;
      } else if (location == AppRoutes.profileSetup) {
        return AppRoutes.profileSetupPhoto;
      } else if (signingIn ||
          location == AppRoutes.home ||
          location == AppRoutes.sessionLoading) {
        // While the profile is loading, Home keeps the existing loading and
        // error behavior. Reevaluate the pending destination after it loads.
        final destination = user?.profileComplete == true
            ? deferred.take()
            : null;
        return destination ??
            (location == AppRoutes.home ? null : AppRoutes.home);
      }
    case AuthenticationStatus.initial || null:
      if (auth.hasError) {
        rememberDestination();
        return signingIn ? null : AppRoutes.signIn;
      }
      if (signingIn || location == AppRoutes.sessionLoading) return null;
      rememberDestination();
      return AppRoutes.sessionLoading;
  }
  return null;
}

bool _isRestrictedAccountRoute(String path) =>
    path == AppRoutes.blockedAccountDeletion ||
    path == AppRoutes.blockedDataExports ||
    path == AppRoutes.appeals ||
    path.startsWith('${AppRoutes.appeals}/');
