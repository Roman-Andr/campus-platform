import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/router/adaptive_panes.dart';
import '../../../../core/router/app_router.dart';
import '../../../assistant/presentation/assistant_context.dart';
import '../../../communities/community_screens.dart';
import '../../../complaints/presentation/complaint_form.dart';
import '../../../translation/presentation/translatable_text.dart';
import '../listing_share_button.dart';
import 'listing_translation.dart';

/// Renders actions in toolbar order; each detail screen decides who sees them.
List<Widget> listingDetailToolbar(
  ListingOutput listing, {
  required bool showShare,
  required bool showReport,
  Widget? bookmark,
  String? reportSubject,
}) => [
  if (showShare && ListingShareButton.available(listing))
    ListingShareButton(listing: listing),
  if (listing.status != ListingStatus.draft &&
      listing.status != ListingStatus.hidden)
    AssistantContextButton(
      target: (kind: AssistantContextKind.listing, id: listing.id),
      iconOnly: true,
    ),
  ?bookmark,
  if (showReport)
    ReportContentButton(
      type: ComplaintTargetType.listing,
      id: listing.id,
      subject: reportSubject ?? listing.title,
    ),
];

class ListingDetailPage extends StatelessWidget {
  const ListingDetailPage({
    required this.title,
    required this.labels,
    required this.description,
    required this.author,
    required this.favorite,
    required this.gallery,
    this.translationListing,
    this.appBarTitle,
    this.clubPageId,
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
  final ListingOutput? translationListing;
  final String? appBarTitle;
  final String? clubPageId;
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
                children: [
                  ...labels,
                  if (clubPageId case final pageId?)
                    ClubListingLink(pageId: pageId),
                ],
              ),
            ),
            favorite,
          ],
        ),
        TranslatableText(
          original: title,
          objectId: listingTranslationId(translationListing),
          source: TranslationSource.listingTitle,
          buildText: (context, text) => Semantics(
            header: true,
            child: Text(
              text,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ),
        const SizedBox(height: CampusSpace.sm),
        TranslatableText(
          original: description,
          objectId: listingTranslationId(translationListing),
          source: TranslationSource.listingDescription,
        ),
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

Widget? listingBackButton(BuildContext context) =>
    paneBackButton(context, AppRoutes.things);
