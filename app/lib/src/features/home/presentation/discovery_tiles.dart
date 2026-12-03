import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/icons.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/domain/feed.dart';
import '../../listings/presentation/listing_photos.dart';

const _tileIconSize = CampusSpace.lg + CampusSpace.xs;

class DiscoveryTiles extends StatelessWidget {
  const DiscoveryTiles({
    required this.onThings,
    required this.onKind,
    this.thingsPreview,
    super.key,
  });

  final VoidCallback onThings;
  final ValueChanged<FeedKind> onKind;
  final ListingOutput? thingsPreview;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = CampusColors.of(context);
    final things = _DiscoveryTile(
      key: const Key('discovery-things'),
      order: 0,
      label: l.discoveryThings,
      description: l.discoveryThingsHint,
      icon: CampusBoxIcon(color: colors.ink, size: _tileIconSize),
      background: colors.highlightSurface,
      foreground: colors.ink,
      onTap: onThings,
      featured: true,
      preview: thingsPreview,
    );
    final help = _DiscoveryTile(
      key: const ValueKey('discovery-help'),
      order: 1,
      label: l.discoveryHelp,
      description: l.discoveryHelpHint,
      icon: Icon(
        Icons.volunteer_activism_outlined,
        color: colors.ink,
        size: _tileIconSize,
      ),
      background: colors.tintedSurface,
      foreground: colors.ink,
      onTap: () => onKind(FeedKind.help),
    );
    final skills = _DiscoveryTile(
      key: const ValueKey('discovery-skill'),
      order: 2,
      label: l.discoverySkills,
      description: l.discoverySkillsHint,
      icon: Icon(Icons.school_outlined, color: colors.ink, size: _tileIconSize),
      background: colors.tintedSurface,
      foreground: colors.ink,
      onTap: () => onKind(FeedKind.skill),
    );
    final events = _DiscoveryTile(
      key: const ValueKey('discovery-event'),
      order: 3,
      label: l.discoveryEvents,
      description: l.discoveryEventsHint,
      icon: Icon(Icons.event_outlined, color: colors.ink, size: _tileIconSize),
      background: colors.tintedSurface,
      foreground: colors.ink,
      onTap: () => onKind(FeedKind.event),
    );
    final purchases = _DiscoveryTile(
      key: const ValueKey('discovery-purchase'),
      order: 4,
      label: l.discoveryPurchases,
      description: l.discoveryPurchasesHint,
      icon: Icon(
        Icons.shopping_basket_outlined,
        color: colors.ink,
        size: _tileIconSize,
      ),
      background: colors.highlightSurface,
      foreground: colors.ink,
      onTap: () => onKind(FeedKind.purchase),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: _layout(context, things, help, skills, events, purchases),
      ),
    );
  }

  Widget _layout(
    BuildContext context,
    Widget things,
    Widget help,
    Widget skills,
    Widget events,
    Widget purchases,
  ) {
    final unit = Theme.of(context).textTheme.bodySmall!.fontSize!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final singleColumn =
            constraints.maxWidth < CampusGeometry.target * 6 ||
            MediaQuery.textScalerOf(context).scale(unit) > unit * 1.3;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: CampusSpace.sm,
          children: singleColumn
              ? [things, help, skills, events, purchases]
              : [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: CampusSpace.sm,
                      children: [
                        Expanded(flex: 4, child: things),
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: CampusSpace.sm,
                            children: [help, skills],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: CampusSpace.sm,
                      children: [
                        Expanded(child: events),
                        Expanded(child: purchases),
                      ],
                    ),
                  ),
                ],
        );
      },
    );
  }
}

class _DiscoveryTile extends StatefulWidget {
  const _DiscoveryTile({
    required this.order,
    required this.label,
    required this.description,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.featured = false,
    this.preview,
    super.key,
  });

  final double order;
  final String label;
  final String description;
  final Widget icon;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;
  final bool featured;
  final ListingOutput? preview;

  @override
  State<_DiscoveryTile> createState() => _DiscoveryTileState();
}

class _DiscoveryTileState extends State<_DiscoveryTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    final listing = widget.preview;
    final unit = typography.bodySmall!.fontSize!;
    final showArtwork =
        MediaQuery.textScalerOf(context).scale(unit) <= unit * 1.3;
    final title =
        (widget.featured ? typography.titleLarge : typography.titleMedium)
            ?.copyWith(color: widget.foreground, fontWeight: FontWeight.w700);
    final tileIcon = ExcludeSemantics(child: widget.icon);
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label, style: title),
        Text(
          widget.description,
          style: typography.bodySmall?.copyWith(
            color: widget.foreground,
            height: 1.25,
          ),
        ),
      ],
    );
    return FocusTraversalOrder(
      order: NumericFocusOrder(widget.order),
      child: Semantics(
        container: true,
        sortKey: OrdinalSortKey(widget.order),
        label: '${widget.label}\n${widget.description}',
        button: true,
        child: _surface(
          context,
          listing,
          showArtwork,
          tileIcon,
          ExcludeSemantics(child: text),
        ),
      ),
    );
  }

  Widget _surface(
    BuildContext context,
    ListingOutput? listing,
    bool showArtwork,
    Widget tileIcon,
    Widget text,
  ) => Material(
    color: widget.background,
    borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: widget.onTap,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
          border:
              _focused &&
                  FocusManager.instance.highlightMode ==
                      FocusHighlightMode.traditional
              ? Border.all(
                  color: Theme.of(context).colorScheme.onSurface,
                  width: CampusGeometry.focusWidth,
                )
              : null,
        ),
        child: widget.featured
            ? Stack(
                children: [
                  if (showArtwork)
                    Positioned.fill(
                      child: ExcludeSemantics(
                        child: FractionallySizedBox(
                          alignment: AlignmentDirectional.centerEnd,
                          widthFactor: .62,
                          child: listing != null
                              ? ShaderMask(
                                  blendMode: BlendMode.dstIn,
                                  shaderCallback: (bounds) => LinearGradient(
                                    begin: AlignmentDirectional.centerStart
                                        .resolve(Directionality.of(context)),
                                    end: AlignmentDirectional.centerEnd.resolve(
                                      Directionality.of(context),
                                    ),
                                    colors: const [
                                      Colors.transparent,
                                      Colors.white,
                                    ],
                                    stops: const [0, .72],
                                  ).createShader(bounds),
                                  child: ListingPreview(
                                    listing: listing,
                                    fallback: _ThingsArtwork(
                                      color: widget.foreground,
                                    ),
                                  ),
                                )
                              : _ThingsArtwork(color: widget.foreground),
                        ),
                      ),
                    ),
                  Padding(
                    padding: CampusSpace.page,
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: showArtwork ? .62 : 1,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CampusSpace.xs,
                        children: [tileIcon, text],
                      ),
                    ),
                  ),
                ],
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: CampusGeometry.target + CampusSpace.xl,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CampusSpace.sm + CampusSpace.xs,
                    vertical: CampusSpace.sm,
                  ),
                  child: Row(
                    spacing: CampusSpace.sm,
                    children: [
                      tileIcon,
                      Expanded(child: text),
                    ],
                  ),
                ),
              ),
      ),
    ),
  );
}

class _ThingsArtwork extends StatelessWidget {
  const _ThingsArtwork({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Align(
    alignment: const AlignmentDirectional(.35, .7),
    child: CampusBoxIcon(
      color: color.withValues(alpha: .25),
      size: CampusGeometry.target + CampusSpace.lg,
    ),
  );
}
