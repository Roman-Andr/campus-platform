import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_failure_message.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/l10n/l10n.dart';

class DiscoveryPagination extends StatefulWidget {
  const DiscoveryPagination({required this.loadMore, super.key});

  final Future<void> Function()? loadMore;

  @override
  State<DiscoveryPagination> createState() => _DiscoveryPaginationState();
}

class _DiscoveryPaginationState extends State<DiscoveryPagination>
    with AutomaticKeepAliveClientMixin {
  bool busy = false;
  Object? error;

  @override
  bool get wantKeepAlive => true;

  Future<void> _load() async {
    final loadMore = widget.loadMore;
    if (busy || loadMore == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await loadMore();
    } catch (exception) {
      if (mounted) setState(() => error = exception);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: CampusSpace.sm),
      child: error == null
          ? Center(
              child: BusyAction(
                label: l.listingsMore,
                onPressed: widget.loadMore == null ? null : _load,
                busy: busy,
              ),
            )
          : InlineNotice(
              tone: NoticeTone.error,
              message: l.discoveryMoreFailed(apiFailureMessage(l, error!)),
              action: TextButton(
                onPressed: widget.loadMore == null ? null : _load,
                child: Text(l.errorRetry),
              ),
            ),
    );
  }
}
