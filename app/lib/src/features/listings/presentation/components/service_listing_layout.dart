import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/router/app_router.dart';

class ListingDetailPage extends StatelessWidget {
  const ListingDetailPage({
    required this.title,
    required this.labels,
    required this.description,
    required this.author,
    required this.favorite,
    required this.gallery,
    this.appBarTitle,
    this.chat,
    this.authorTrailing,
    this.appBarActions = const [],
    this.summary = const [],
    this.details = const [],
    this.actions = const [],
    this.onRefresh,
    super.key,
  });

  final String title;
  final List<Widget> labels;
  final String description;
  final AuthorViewData author;
  final Widget favorite;
  final Widget gallery;
  final String? appBarTitle;
  final Widget? chat;
  final Widget? authorTrailing;
  final List<Widget> appBarActions;
  final List<Widget> summary;
  final List<Widget> details;
  final List<Widget> actions;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => ListingDetailLayout(
    appBar: AppBar(
      leading: listingBackButton(context),
      title: appBarTitle == null ? null : Text(appBarTitle!),
      actions: appBarActions,
    ),
    onRefresh: onRefresh,
    content: Column(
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
          child: Text(title, style: Theme.of(context).textTheme.headlineMedium),
        ),
        const SizedBox(height: CampusSpace.sm),
        Text(description),
        for (final block in summary) ...[
          const SizedBox(height: CampusSpace.md),
          block,
        ],
        const SizedBox(height: CampusSpace.md),
        ListingDetailCard(
          children: [
            AuthorRow(data: author, trailing: authorTrailing),
            if (chat != null)
              Align(alignment: AlignmentDirectional.centerStart, child: chat),
          ],
        ),
        for (final detail in details) ...[
          const SizedBox(height: CampusSpace.md),
          detail,
        ],
      ],
    ),
    actions: actions,
  );
}

class ListingDetailLayout extends StatelessWidget {
  const ListingDetailLayout({
    required this.appBar,
    required this.content,
    this.actions = const [],
    this.onRefresh,
    super.key,
  });

  final PreferredSizeWidget appBar;
  final Widget content;
  final List<Widget> actions;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final refresh = onRefresh;
    final scroll = SingleChildScrollView(
      physics: refresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: CampusSpace.page,
      child: content,
    );
    return Scaffold(
      appBar: appBar,
      body: SafeArea(
        bottom: actions.isEmpty,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: refresh == null
                ? scroll
                : RefreshIndicator(onRefresh: refresh, child: scroll),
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
}

class ListingDetailCard extends StatelessWidget {
  const ListingDetailCard({
    required this.children,
    this.margin = const EdgeInsets.only(bottom: CampusSpace.sm),
    this.padding = CampusSpace.page,
    super.key,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Card(
      margin: margin,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    ),
  );
}

/// A listing pushed from another section can be the first page in its pane.
/// Let the router unwind the caller's stack when the nested navigator cannot.
Widget? listingBackButton(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  if (router == null ||
      (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)) {
    return null;
  }
  return BackButton(
    onPressed: () =>
        router.canPop() ? router.pop() : router.go(AppRoutes.things),
  );
}
