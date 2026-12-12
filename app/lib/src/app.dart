import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/design_system/foundations/tokens.dart';
import 'core/design_system/motion/campus_motion.dart';
import 'core/l10n/l10n.dart';
import 'core/realtime/realtime_status_view.dart';
import 'core/router/app_router.dart';
import 'core/telegram/telegram_chrome.dart';
import 'core/telegram/telegram_mini_app.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/offline_banner.dart';
import 'features/assistant/presentation/android_assistant_share.dart';
import 'features/consents/presentation/consents_screen.dart';
import 'features/settings/application/settings_controller.dart';
import 'features/settings/domain/app_settings.dart';

/// Root widget: applies the router, localization and theme settings.
class CampusApp extends ConsumerWidget {
  const CampusApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsControllerProvider).value ?? const AppSettings();
    final telegram = ref.watch(telegramMiniAppProvider);
    final router = ref.watch(appRouterProvider);

    Widget app(ThemeMode mode) => MaterialApp.router(
      routerConfig: router,
      onGenerateTitle: (context) => context.l10n.appTitle,
      locale: settings.language.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.forPalette(settings.paletteId, Brightness.light),
      darkTheme: AppTheme.forPalette(settings.paletteId, Brightness.dark),
      themeMode: mode,
      themeAnimationDuration: CampusMotion.duration(
        context,
        CampusMotion.theme,
      ),
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final contents = AndroidAssistantShare(
          router: router,
          child: CampusMotionVisibility(
            child: RealtimeStatusBanner(
              child: OfflineBanner(
                child: ConsentGuard(child: child ?? const SizedBox.shrink()),
              ),
            ),
          ),
        );
        return telegram == null
            ? contents
            : TelegramBackButton(
                app: telegram,
                router: router,
                child: TelegramCompactLayout(child: contents),
              );
      },
    );

    if (telegram == null) return app(settings.themeMode);
    return ListenableBuilder(
      listenable: telegram,
      builder: (context, child) =>
          app(telegram.isDark ? ThemeMode.dark : ThemeMode.light),
    );
  }
}
