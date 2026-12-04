import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/time/city_time.dart';
import 'package:campus/src/features/notifications/application/notification_settings.dart';
import 'package:campus/src/features/notifications/application/notifications.dart';
import 'package:campus/src/features/notifications/application/push_permission.dart';
import 'package:campus/src/features/notifications/domain/notification_feed.dart';
import 'package:campus/src/features/notifications/presentation/notification_settings_screen.dart';
import 'package:campus/src/features/notifications/presentation/notifications_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../helpers/fake_api.dart';
import 'fixtures.dart';

void main() {
  setUpAll(() async {
    final manrope = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      manrope.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await manrope.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  // Simulate a device in the same zone as the signed-in profile. The
  // rendered zone annotation must not depend on the host running the test.
  final zone = cityLocation('Europe/Moscow');
  NotificationOutput item({
    required String id,
    required int sequence,
    required String type,
    required String ru,
    required String en,
    required int minute,
    required String objectId,
    required Map<String, Object?> params,
    int eventCount = 1,
    bool read = false,
  }) {
    final time = tz.TZDateTime.from(
      DateTime.utc(2026, 11, 14, 9, minute),
      zone,
    );
    return NotificationOutput(
      id: id,
      sequence: sequence,
      type: type,
      objectId: objectId,
      occurredAt: time,
      createdAt: time,
      text: {'ru': ru, 'en': en},
      params: params,
      eventCount: eventCount,
      read: read,
    );
  }

  final previousZone = tz.local;
  setUpAll(() => tz.setLocalLocation(zone));
  tearDownAll(() => tz.setLocalLocation(previousZone));

  final notifications = [
    item(
      id: 'offer',
      sequence: 4,
      type: 'listing.offer',
      en:
          'A place in the queue is available for you. '
          'Confirm it before the timer ends.',
      ru:
          'Для вас освободилось место в очереди. '
          'Подтвердите его до истечения таймера.',
      minute: 8,
      objectId: 'listing-1',
      params: {'listing_id': 'listing-1', 'entry_id': 'entry-1'},
    ),
    item(
      id: 'message',
      sequence: 3,
      type: 'message.received',
      // A released group reports its count and only the chat destination.
      ru: 'Новых сообщений в чате: 3',
      en: 'New chat messages: 3',
      minute: 5,
      objectId: 'chat-1',
      params: {'chat_id': 'chat-1'},
      eventCount: 3,
    ),
    item(
      id: 'joined',
      sequence: 2,
      type: 'listing.waitlist_joined',
      read: true,
      en: 'Someone joined the queue of your listing.',
      ru: 'В очередь вашего объявления встал новый участник.',
      minute: 3,
      objectId: 'listing-2',
      params: {'listing_id': 'listing-2'},
    ),
    item(
      id: 'expired',
      sequence: 1,
      type: 'listing.offer_expired',
      read: true,
      en: 'Your place offer has expired.',
      ru: 'Срок вашего предложения места истёк.',
      minute: 1,
      objectId: 'listing-3',
      params: {'listing_id': 'listing-3'},
    ),
  ];
  final settings = NotificationSettingsOutput.fromJson({
    ...notificationSettingsJson(muted: ['chat-1']),
    'digest_email_locale': 'en',
    'types': {
      'listing.offer': true,
      'listing.meeting.reminder': true,
      'message.received': false,
    },
  });

  for (final (name, screen, palette, brightness, locale, scale) in [
    (
      'inbox',
      const NotificationsScreen(),
      PaletteId.lavender,
      Brightness.light,
      'ru',
      1.0,
    ),
    (
      'inbox_large_text',
      const NotificationsScreen(),
      PaletteId.sky,
      Brightness.dark,
      'en',
      2.0,
    ),
    (
      'quiet_hours',
      const NotificationSettingsScreen(),
      PaletteId.sage,
      Brightness.dark,
      'ru',
      1.0,
    ),
    (
      'types_and_channels',
      const NotificationSettingsScreen(),
      PaletteId.lavender,
      Brightness.light,
      'en',
      1.0,
    ),
    (
      'chat_mute',
      const NotificationSettingsScreen(chatId: 'chat-1'),
      PaletteId.peach,
      Brightness.light,
      'en',
      2.0,
    ),
  ]) {
    testWidgets('$name follows the notification design', (tester) async {
      await tester.binding.setSurfaceSize(Size(scale == 2 ? 340 : 390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const boundary = Key('notifications-golden');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            myProfileProvider.overrideWithBuild(
              (_, _) =>
                  UserOutput.fromJson({...userJson, ...filledProfileJson}),
            ),
            notificationsFeedProvider.overrideWithBuild(
              (_, _) =>
                  NotificationFeedState(items: notifications, unreadCount: 2),
            ),
            notificationSettingsProvider.overrideWithBuild(
              (_, _) => (settings: settings, busy: false),
            ),
            pushPermissionProvider.overrideWith(
              (_) => name == 'types_and_channels',
            ),
          ],
          child: MaterialApp(
            theme: CampusTheme.build(palette, brightness),
            locale: Locale(locale),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: RepaintBoundary(key: boundary, child: child),
            ),
            home: screen,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (name == 'types_and_channels') {
        await tester.ensureVisible(
          find.byKey(const ValueKey('message.received')),
        );
        await tester.pumpAndSettle();
      }

      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(boundary),
        matchesGoldenFile('goldens/$name.png'),
      );
      if (name == 'inbox_large_text') {
        await tester.scrollUntilVisible(
          find.text('This offer is no longer available.'),
          240,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
