import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../design_system/foundations/tokens.dart';
import 'telegram_mini_app.dart';

class TelegramBackButton extends StatefulWidget {
  const TelegramBackButton({
    required this.app,
    required this.router,
    required this.child,
    super.key,
  });

  final TelegramMiniApp app;
  final GoRouter router;
  final Widget child;

  @override
  State<TelegramBackButton> createState() => _TelegramBackButtonState();
}

class _TelegramBackButtonState extends State<TelegramBackButton> {
  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_scheduleBack);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.app.ready();
      _updateBack();
    });
  }

  @override
  void didUpdateWidget(TelegramBackButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.setBackButton(null);
      widget.app.ready();
    }
    if (oldWidget.router != widget.router) {
      oldWidget.router.routerDelegate.removeListener(_scheduleBack);
      widget.router.routerDelegate.addListener(_scheduleBack);
    }
    _scheduleBack();
  }

  void _scheduleBack() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateBack();
    });
  }

  void _updateBack() =>
      widget.app.setBackButton(widget.router.canPop() ? _pop : null);

  void _pop() {
    if (widget.router.canPop()) widget.router.pop();
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_scheduleBack);
    widget.app.setBackButton(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TelegramCompactLayout extends StatelessWidget {
  const TelegramCompactLayout({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = math.min(media.size.width, CampusGeometry.railBreakpoint - 1);
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: SizedBox(
          width: width,
          height: double.infinity,
          child: MediaQuery(
            data: media.copyWith(size: Size(width, media.size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}
