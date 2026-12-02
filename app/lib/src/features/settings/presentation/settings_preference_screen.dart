import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/palette.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/design_system/theme/campus_theme.dart';
import '../../../core/l10n/l10n.dart';
import '../application/settings_controller.dart';
import '../domain/app_settings.dart';

enum SettingsPreference { appearance, language }

class SettingsPreferenceScreen extends ConsumerStatefulWidget {
  const SettingsPreferenceScreen({required this.preference, super.key});

  final SettingsPreference preference;

  @override
  ConsumerState<SettingsPreferenceScreen> createState() =>
      _SettingsPreferenceScreenState();
}

class _SettingsPreferenceScreenState
    extends ConsumerState<SettingsPreferenceScreen> {
  bool _saving = false;
  Future<void> Function()? _retry;

  Future<void> _save(Future<void> Function() save) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _retry = null;
    });
    try {
      await save();
    } on Object {
      if (mounted) setState(() => _retry = save);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(settingsControllerProvider);
    final settings = state.value;
    final controller = ref.read(settingsControllerProvider.notifier);
    final appearance = widget.preference == SettingsPreference.appearance;
    return FlowScaffold(
      title: appearance ? l10n.settingsAppearance : l10n.settingsLanguage,
      titleStyle:
          MediaQuery.textScalerOf(context).scale(CampusSpace.md) >
              CampusSpace.lg
          ? Theme.of(context).textTheme.titleLarge
          : null,
      children: [
        if (_saving)
          const LinearProgressIndicator()
        else if (_retry case final retry?)
          InlineNotice(
            message: l10n.settingsSaveError,
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => _save(retry),
              child: Text(l10n.errorRetry),
            ),
          ),
        if (settings == null) ...[
          if (state.hasError)
            InlineNotice(
              message: l10n.settingsLoadError,
              tone: NoticeTone.error,
              action: TextButton(
                onPressed: () => ref.invalidate(settingsControllerProvider),
                child: Text(l10n.errorRetry),
              ),
            )
          else
            const Center(child: CircularProgressIndicator()),
        ] else if (appearance) ...[
          _PalettePicker(
            selected: settings.paletteId,
            onChanged: _saving
                ? null
                : (palette) => _save(() => controller.setPalette(palette)),
          ),
          FormSection(
            title: l10n.settingsTheme,
            child: _PreferenceChoices<ThemeMode>(
              values: ThemeMode.values,
              selected: settings.themeMode,
              label: (mode) => themeModeLabel(l10n, mode),
              onChanged: _saving
                  ? null
                  : (mode) => _save(() => controller.setThemeMode(mode)),
            ),
          ),
        ] else
          Card(
            margin: EdgeInsets.zero,
            child: _PreferenceChoices<AppLanguage>(
              values: AppLanguage.values,
              selected: settings.language,
              label: (language) => languageLabel(l10n, language),
              onChanged: _saving
                  ? null
                  : (language) => _save(() => controller.setLanguage(language)),
            ),
          ),
      ],
    );
  }
}

class _PreferenceChoices<T extends Enum> extends StatelessWidget {
  const _PreferenceChoices({
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
  });

  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => RadioGroup<T>(
    groupValue: selected,
    onChanged: (value) {
      if (value != null) onChanged?.call(value);
    },
    child: Column(
      children: [
        for (final value in values)
          RadioListTile<T>(
            key: ValueKey(value),
            value: value,
            enabled: onChanged != null,
            title: Text(label(value)),
          ),
      ],
    ),
  );
}

class _PalettePicker extends StatelessWidget {
  const _PalettePicker({required this.selected, required this.onChanged});

  final PaletteId selected;
  final ValueChanged<PaletteId>? onChanged;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(title: l10n.settingsPalette),
        RadioGroup<PaletteId>(
          groupValue: selected,
          onChanged: (value) {
            if (value != null) onChanged?.call(value);
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final twoColumns =
                  constraints.maxWidth >= CampusGeometry.target * 6 &&
                  MediaQuery.textScalerOf(context).scale(CampusSpace.md) <=
                      CampusSpace.lg;
              final width = twoColumns
                  ? (constraints.maxWidth - CampusSpace.sm) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: CampusSpace.sm,
                runSpacing: CampusSpace.sm,
                children: [
                  for (final palette in PaletteId.values)
                    SizedBox(
                      width: width,
                      child: Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: RadioListTile<PaletteId>(
                          key: ValueKey(palette),
                          value: palette,
                          selected: selected == palette,
                          enabled: onChanged != null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: CampusSpace.sm,
                          ),
                          title: Text(paletteLabel(l10n, palette)),
                          subtitle: _PalettePreview(
                            colors: CampusTheme.build(
                              palette,
                              brightness,
                            ).colorScheme,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
        child: Row(
          children: [
            for (final color in [
              colors.primary,
              colors.primaryContainer,
              colors.secondaryContainer,
              colors.surface,
            ])
              Expanded(
                child: ColoredBox(
                  color: color,
                  child: const SizedBox(height: CampusSpace.lg),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

String languageLabel(AppLocalizations l10n, AppLanguage language) =>
    switch (language) {
      AppLanguage.system => l10n.settingsLanguageSystem,
      AppLanguage.russian => l10n.settingsLanguageRussian,
      AppLanguage.english => l10n.settingsLanguageEnglish,
    };

String themeModeLabel(AppLocalizations l10n, ThemeMode mode) => switch (mode) {
  ThemeMode.system => l10n.settingsThemeSystem,
  ThemeMode.light => l10n.settingsThemeLight,
  ThemeMode.dark => l10n.settingsThemeDark,
};

String paletteLabel(AppLocalizations l10n, PaletteId palette) =>
    switch (palette) {
      PaletteId.lavender => l10n.paletteLavender,
      PaletteId.sage => l10n.paletteSage,
      PaletteId.sky => l10n.paletteSky,
      PaletteId.peach => l10n.palettePeach,
    };
