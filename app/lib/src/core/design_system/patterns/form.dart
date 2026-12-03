import 'package:material_ui/material_ui.dart';

import '../components/components.dart';
import '../foundations/tokens.dart';

/// Reusable section for description, visibility, audience or feature fields.
class FormSection extends StatelessWidget {
  const FormSection({
    required this.title,
    required this.child,
    this.description,
    super.key,
  });
  final String title;
  final String? description;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: CampusSpace.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(title: title),
          if (description != null)
            Padding(
              padding: const EdgeInsets.only(bottom: CampusSpace.sm),
              child: Text(description!),
            ),
          child,
        ],
      ),
    ),
  );
}

/// Keeps editor composition independent of feature validation and submission.
class EditorScaffold extends StatelessWidget {
  const EditorScaffold({
    required this.title,
    required this.sections,
    required this.actions,
    this.leading,
    this.titleInBody = false,
    this.titleStyle,
    super.key,
  });

  final String title;
  final List<Widget> sections;
  final List<Widget> actions;
  final Widget? leading;

  /// Allows a long title to wrap and the actions to scroll at small heights.
  final bool titleInBody;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return _scaffold(
        context,
        inlineActions:
            keyboard > 0 &&
            constraints.maxHeight - keyboard < CampusGeometry.target * 5,
      );
    },
  );

  Widget _scaffold(BuildContext context, {required bool inlineActions}) {
    final showAppBar =
        !titleInBody ||
        leading != null ||
        (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);
    return Scaffold(
      appBar: showAppBar
          ? AppBar(title: titleInBody ? null : Text(title), leading: leading)
          : null,
      body: titleInBody ? _adaptiveBody() : _body(inlineActions: inlineActions),
      bottomNavigationBar: titleInBody || inlineActions
          ? null
          : BottomActions(children: actions),
    );
  }

  Widget _body({required bool inlineActions}) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: CampusGeometry.readingWidth),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: CampusSpace.page,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final section in sections)
                Padding(
                  padding: const EdgeInsets.only(bottom: CampusSpace.md),
                  child: section,
                ),
              if (inlineActions) BottomActions(children: actions),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _adaptiveBody() => SafeArea(
    bottom: false,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final inlineActions = constraints.maxHeight < CampusGeometry.target * 5;
        return Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: CampusGeometry.readingWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: CampusSpace.page,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: CampusSpace.md,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style:
                                      titleStyle ??
                                      Theme.of(context)
                                          .textTheme
                                          .headlineMedium,
                                ),
                              ),
                              ...sections,
                            ],
                          ),
                        ),
                        if (inlineActions) BottomActions(children: actions),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (!inlineActions) BottomActions(children: actions),
          ],
        );
      },
    ),
  );
}

class TimelineEntry extends StatelessWidget {
  const TimelineEntry({
    required this.title,
    required this.detail,
    required this.icon,
    this.trailing,
    this.accentIcon = false,
    super.key,
  });
  final String title;
  final String detail;
  final IconData icon;
  final Widget? trailing;
  final bool accentIcon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: accentIcon
              ? SizedBox.square(
                  dimension: CampusGeometry.target,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(
                        CampusGeometry.controlRadius,
                      ),
                    ),
                    child: Icon(
                      icon,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                )
              : Icon(icon),
        ),
        const SizedBox(width: CampusSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              Text(detail),
              ?trailing,
            ],
          ),
        ),
      ],
    ),
  );
}
