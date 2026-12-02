import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';

/// A single-column step with actions at the foot of the viewport when
/// space permits. The content and actions scroll together when the keyboard
/// or large text leaves less room. Eager layout keeps form fields mounted.
class FlowScaffold extends StatelessWidget {
  const FlowScaffold({
    required this.title,
    required this.children,
    this.footer = const [],
    this.icon,
    this.titleStyle,
    this.leading,
    this.appBarActions = const [],
    this.automaticallyImplyLeading = true,
    this.scrollKey,
    this.onRefresh,
    this.wrapBody,
    this.pinFooter = false,
    this.titleInAppBar = false,
    this.contentPadding = CampusSpace.section,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> footer;
  final IconData? icon;
  final TextStyle? titleStyle;
  final Widget? leading;
  final List<Widget> appBarActions;
  final bool automaticallyImplyLeading;
  final Key? scrollKey;
  final RefreshCallback? onRefresh;
  final Widget Function(Widget body)? wrapBody;
  final bool pinFooter;
  final bool titleInAppBar;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final body = SafeArea(child: LayoutBuilder(builder: _layout));
    return Scaffold(
      appBar:
          titleInAppBar ||
              leading != null ||
              appBarActions.isNotEmpty ||
              (automaticallyImplyLeading &&
                  (ModalRoute.of(context)?.impliesAppBarDismissal ?? false))
          ? AppBar(
              title: titleInAppBar ? Text(title) : null,
              centerTitle: titleInAppBar ? true : null,
              leading: leading,
              automaticallyImplyLeading: automaticallyImplyLeading,
              actions: appBarActions,
            )
          : null,
      body: wrapBody?.call(body) ?? body,
    );
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    // On short viewports or with very large text, the actions stay reachable
    // by scrolling with the rest of the step.
    final canPin =
        pinFooter &&
        footer.isNotEmpty &&
        constraints.maxHeight >= CampusGeometry.target * 8 &&
        MediaQuery.textScalerOf(context).scale(CampusSpace.md) <=
            CampusSpace.lg;
    final content = _scroll(context, constraints, inlineFooter: !canPin);
    final refreshed = onRefresh == null
        ? content
        : RefreshIndicator(onRefresh: onRefresh!, child: content);
    if (!canPin) return refreshed;
    return Column(
      children: [
        Expanded(child: refreshed),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth + CampusSpace.lg * 2,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                CampusSpace.lg,
                CampusSpace.sm,
                CampusSpace.lg,
                CampusSpace.md,
              ),
              child: _actions(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _scroll(
    BuildContext context,
    BoxConstraints constraints, {
    required bool inlineFooter,
  }) => SingleChildScrollView(
    key: scrollKey,
    physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
    padding: contentPadding,
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: CampusGeometry.readingWidth,
          minHeight: inlineFooter
              ? math.max(0, constraints.maxHeight - contentPadding.vertical)
              : 0,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (icon case final icon?) ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ExcludeSemantics(
                      child: CircleAvatar(
                        radius: CampusSpace.lg,
                        child: Icon(icon),
                      ),
                    ),
                  ),
                  const SizedBox(height: CampusSpace.md),
                ],
                if (!titleInAppBar)
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style:
                          titleStyle ??
                          Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                for (final (index, child) in children.indexed) ...[
                  if (!titleInAppBar || index > 0)
                    const SizedBox(height: CampusSpace.md),
                  child,
                ],
              ],
            ),
            if (inlineFooter && footer.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: CampusSpace.lg),
                child: _actions(),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _actions() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: footer);
}
