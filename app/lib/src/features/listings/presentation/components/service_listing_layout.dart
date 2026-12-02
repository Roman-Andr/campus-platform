import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';

class ServiceListingLayout extends StatelessWidget {
  const ServiceListingLayout({
    required this.title,
    required this.labels,
    required this.description,
    required this.author,
    required this.favorite,
    required this.gallery,
    this.chat,
    this.authorTrailing,
    this.appBarActions = const [],
    this.details = const [],
    this.actions = const [],
    super.key,
  });

  final String title;
  final List<Widget> labels;
  final String description;
  final AuthorViewData author;
  final Widget favorite;
  final Widget gallery;
  final Widget? chat;
  final Widget? authorTrailing;
  final List<Widget> appBarActions;
  final List<Widget> details;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(actions: appBarActions),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: CampusGeometry.readingWidth,
          ),
          child: SingleChildScrollView(
            padding: CampusSpace.page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                gallery,
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: CampusSpace.sm,
                        runSpacing: CampusSpace.sm,
                        children: labels,
                      ),
                    ),
                    favorite,
                  ],
                ),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: CampusSpace.sm),
                Text(description),
                const SizedBox(height: CampusSpace.md),
                ServiceInteractionCard(
                  children: [
                    AuthorRow(data: author, trailing: authorTrailing),
                    if (chat != null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: chat,
                      ),
                  ],
                ),
                for (final detail in details) ...[
                  const SizedBox(height: CampusSpace.md),
                  detail,
                ],
              ],
            ),
          ),
        ),
      ),
    ),
    bottomNavigationBar: actions.isEmpty
        ? null
        : BottomActions(
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: CampusGeometry.readingWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: actions,
                  ),
                ),
              ),
            ],
          ),
  );
}

class ServiceInteractionCard extends StatelessWidget {
  const ServiceInteractionCard({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Card(
      margin: const EdgeInsets.only(bottom: CampusSpace.sm),
      child: Padding(
        padding: CampusSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    ),
  );
}
