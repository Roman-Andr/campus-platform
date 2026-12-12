import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/network_status.dart';
import '../design_system/foundations/tokens.dart';
import '../l10n/l10n.dart';

/// Shows a strip above [child] while the app is offline.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(networkStatusProvider);
    return Column(
      children: [
        online ? const SizedBox.shrink() : const _OfflineStrip(),
        // The strip already takes the status bar area.
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: !online,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _OfflineStrip extends StatelessWidget {
  const _OfflineStrip();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = theme.colorScheme.inverseSurface;
    final foreground = theme.colorScheme.onInverseSurface;
    final brightness = ThemeData.estimateBrightnessForColor(background);
    final media = MediaQuery.of(context);
    final height = media.size.height - media.viewInsets.bottom;
    // Reserve room for the focused field when the keyboard leaves little space.
    final compact = height - media.padding.top < CampusGeometry.target * 5;
    final l10n = context.l10n;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Material(
        color: background,
        child: SafeArea(
          bottom: false,
          child: Semantics(
            liveRegion: true,
            hint: compact ? l10n.offlineActionsHint : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.cloud_off_outlined, size: 18, color: foreground),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.offlineBanner,
                          style: TextStyle(color: foreground),
                        ),
                        if (!compact)
                          Text(
                            l10n.offlineActionsHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: foreground,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
