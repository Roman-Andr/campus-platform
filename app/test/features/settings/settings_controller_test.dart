import 'dart:io';

import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/data/settings_repository.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';

void main() {
  test('palette and brightness survive reopening SQLite', () async {
    final directory = await Directory.systemTemp.createTemp('campus-theme-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('campus.sqlite'));

    Future<void> openSettings(
      AppSettings expected, {
      PaletteId? palette,
      ThemeMode? mode,
    }) async {
      final database = AppDatabase(NativeDatabase(file));
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      try {
        final provider = settingsControllerProvider;
        expect(await container.read(provider.future), expected);
        final controller = container.read(provider.notifier);
        if (palette != null) await controller.setPalette(palette);
        if (mode != null) await controller.setThemeMode(mode);
      } finally {
        container.dispose();
        await database.close();
      }
    }

    await openSettings(
      const AppSettings(),
      palette: PaletteId.sage,
      mode: ThemeMode.dark,
    );
    await openSettings(
      const AppSettings(paletteId: PaletteId.sage, themeMode: ThemeMode.dark),
      mode: ThemeMode.light,
    );
    await openSettings(
      const AppSettings(paletteId: PaletteId.sage, themeMode: ThemeMode.light),
      palette: PaletteId.sky,
    );
    await openSettings(
      const AppSettings(paletteId: PaletteId.sky, themeMode: ThemeMode.light),
    );
  });

  test('changes are applied and persisted', () async {
    final database = createTestDatabase();
    final container = createTestContainer(database);
    final controller = container.read(settingsControllerProvider.notifier);

    expect(
      await container.read(settingsControllerProvider.future),
      const AppSettings(),
    );

    await controller.setLanguage(AppLanguage.russian);
    await controller.setThemeMode(ThemeMode.dark);
    await controller.setPalette(PaletteId.sage);

    const expected = AppSettings(
      language: AppLanguage.russian,
      themeMode: ThemeMode.dark,
      paletteId: PaletteId.sage,
    );
    expect(container.read(settingsControllerProvider).value, expected);
    expect(await DriftSettingsRepository(database).load(), expected);
  });
}
