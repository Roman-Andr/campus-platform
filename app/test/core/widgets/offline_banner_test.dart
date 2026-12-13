import 'dart:async';

import 'package:campus/src/core/api/network_status.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';

void main() {
  late StreamController<bool> network;

  setUp(() {
    network = StreamController<bool>.broadcast();
    addTearDown(network.close);
  });

  Future<void> setNetwork(
    WidgetTester tester, {
    required bool available,
  }) async {
    network.add(available);
    await tester.pumpAndSettle();
  }

  testWidgets('is shown while the device has no network', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('ru')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      network: network.stream,
    );
    expect(find.text('Нет подключения к сети'), findsNothing);

    await setNetwork(tester, available: false);
    expect(find.text('Нет подключения к сети'), findsOneWidget);
    // The app stays usable under the strip.
    expect(find.text('Пока ничего нет'), findsOneWidget);

    await setNetwork(tester, available: true);
    expect(find.text('Нет подключения к сети'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('offline status icons contrast in $brightness', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        network: network.stream,
      );
      await setNetwork(tester, available: false);
      final icon = find.byIcon(Icons.cloud_off_outlined);
      final theme = Theme.of(tester.element(icon));
      expect(theme.brightness, brightness);
      final region = find.ancestor(
        of: icon,
        matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        region.first,
      );
      final icons = overlay.value.statusBarIconBrightness;
      expect(icons, brightness);
      final light = icons == Brightness.light;
      final surface = theme.colorScheme.inverseSurface.computeLuminance();
      final contrast = light ? 1.05 / (surface + .05) : (surface + .05) / .05;
      expect(contrast, greaterThanOrEqualTo(3));
      await setNetwork(tester, available: true);
      expect(region, findsNothing);
    });
  }

  testWidgets('is shown when the server cannot be reached', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final container = await tester.pumpCampusApp(InMemorySettingsRepository());

    container.read(networkStatusProvider.notifier).unreachable();
    await tester.pumpAndSettle();

    expect(find.text("You're offline"), findsOneWidget);
  });
}
