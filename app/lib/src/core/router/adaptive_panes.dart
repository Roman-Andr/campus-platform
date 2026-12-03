import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../design_system/foundations/tokens.dart';
import '../design_system/motion/campus_motion.dart';

/// Keeps each pane in the same element tree when the window crosses a
/// breakpoint. The detail pane contains the router's own navigator.
class AdaptivePanes extends StatefulWidget {
  const AdaptivePanes({
    required this.list,
    required this.detail,
    required this.hasDetail,
    super.key,
  });

  final Widget list;
  final Widget detail;
  final bool hasDetail;

  @override
  State<AdaptivePanes> createState() => _AdaptivePanesState();
}

class _AdaptivePanesState extends State<AdaptivePanes> {
  bool _listVisited = false;

  @override
  Widget build(BuildContext context) {
    final wide =
        MediaQuery.sizeOf(context).width >= CampusGeometry.wideBreakpoint;
    final showList = wide || !widget.hasDetail;
    final showDetail = wide || widget.hasDetail;
    _listVisited |= showList;

    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          if (_listVisited)
            PositionedDirectional(
              key: const Key('list-pane'),
              start: 0,
              end: wide
                  ? constraints.maxWidth - CampusGeometry.listPaneWidth
                  : 0,
              top: 0,
              bottom: 0,
              child: Offstage(
                offstage: !showList,
                child: ExcludeFocus(
                  excluding: !showList,
                  child: CampusMotionVisibility(
                    active: showList,
                    child: FocusTraversalGroup(child: widget.list),
                  ),
                ),
              ),
            ),
          PositionedDirectional(
            key: const Key('detail-pane'),
            start: wide ? CampusGeometry.listPaneWidth + 1 : 0,
            end: 0,
            top: 0,
            bottom: 0,
            child: Offstage(
              offstage: !showDetail,
              child: ExcludeFocus(
                excluding: !showDetail,
                child: CampusMotionVisibility(
                  active: showDetail,
                  child: FocusTraversalGroup(child: widget.detail),
                ),
              ),
            ),
          ),
          if (wide)
            const PositionedDirectional(
              start: CampusGeometry.listPaneWidth,
              top: 0,
              bottom: 0,
              child: VerticalDivider(width: 1, thickness: 1),
            ),
        ],
      ),
    );
  }
}

/// An empty detail pane while the user is choosing an item from the list.
class PanePrompt extends StatelessWidget {
  const PanePrompt(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: CampusSpace.section,
        child: Text(
          label,
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}

/// A detail opened from another section can be the first page of its pane.
Widget? paneBackButton(BuildContext context, String listLocation) {
  final router = GoRouter.maybeOf(context);
  if (router == null ||
      (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)) {
    return null;
  }
  return BackButton(
    onPressed: () => router.canPop() ? router.pop() : router.go(listLocation),
  );
}
