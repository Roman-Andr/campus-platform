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
  final time = tz.TZDateTime.from(
    DateTime.utc(2026, 11, 14, 9),
    cityLocation('Europe/Moscow'),
  );
  NotificationOutput item({
    required String id,
    required int sequence,
    required String type,
    required String ru,
    required String en,
    Map<String, Object?> params = const {'listing_id': 'listing-1'},
    bool read = false,
  }) => NotificationOutput(
    id: id,
    sequence: sequence,
    type: type,
    objectId: null,
    occurredAt: time,
    createdAt: time,
    text: {'ru': ru, 'en': en},
    params: params,
    read: read,
  );

  final previousZone = tz.local;
  setUpAll(() => tz.setLocalLocation(time.location));
  tearDownAll(() => tz.setLocalLocation(previousZone));

  final notifications = [
    item(
      id: 'message',
      sequence: 3,
      type: 'message.received',
      ru: 'Аня написала в чате «Книги по статистике».',
      en: 'Anna sent a message in the Statistics Books chat.',
      params: {'chat_id': 'chat-1', 'message_sequence': 7},
    ),
    item(
      id: 'offer',
      sequence: 2,
      type: 'listing.offer',
      en: 'A place is available for the board game night.',
      ru: 'Освободилось место на вечере настольных игр.',
    ),
    item(
      id: 'expired',
      sequence: 1,
      type: 'listing.offer_expired',
      read: true,
      en: 'The place offered for the university tour has expired.',
      ru: 'Истекло предложение места на экскурсию по университету.',
    ),
  ];
  final settings = NotificationSettingsOutput.fromJson({
    ...notificationSettingsJson(muted: ['chat-1']),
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
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
