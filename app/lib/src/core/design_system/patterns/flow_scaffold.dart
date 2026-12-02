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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar:
          leading != null ||
              appBarActions.isNotEmpty ||
              (automaticallyImplyLeading &&
                  (ModalRoute.of(context)?.impliesAppBarDismissal ?? false))
          ? AppBar(
              leading: leading,
              automaticallyImplyLeading: automaticallyImplyLeading,
              actions: appBarActions,
            )
          : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            key: scrollKey,
            padding: CampusSpace.section,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: CampusGeometry.readingWidth,
                  minHeight: math.max(
                    0,
                    constraints.maxHeight - CampusSpace.section.vertical,
                  ),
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
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: titleStyle ?? theme.textTheme.headlineMedium,
                          ),
                        ),
                        for (final child in children) ...[
                          const SizedBox(height: CampusSpace.md),
                          child,
                        ],
                      ],
                    ),
                    if (footer.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: CampusSpace.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: footer,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
