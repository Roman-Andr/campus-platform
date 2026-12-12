import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../assistant/presentation/assistant_context.dart';
import '../../calendar/presentation/add_to_calendar.dart';
import '../application/booking.dart';
import '../domain/booking_grid.dart';

class BookingResourcesScreen extends ConsumerWidget {
  const BookingResourcesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final resources = ref.watch(bookingResourcesProvider);
    final managed = ref.watch(managedResourcesProvider).asData?.value;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.bookingResources)),
      body: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.event_available_outlined),
            title: Text(l10n.bookingMine),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.myResourceBookings),
          ),
          if (managed != null && managed.areas.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(l10n.resourceManagementTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.managedResources),
            ),
          const Divider(),
          Expanded(
            child: resources.when(
              loading: _loading,
              error: (error, _) => ApiErrorView(
                error: error,
                onRetry: () => ref.invalidate(bookingResourcesProvider),
              ),
              data: (catalog) => catalog.items.isEmpty
                  ? Center(child: Text(l10n.bookingNoResources))
                  : ListView.builder(
                      itemCount: catalog.items.length,
                      itemBuilder: (context, index) {
                        final resource = catalog.items[index];
                        return ListTile(
                          title: Text(resource.name),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              context.push(AppRoutes.resourceOf(resource.id)),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class ResourceSlotsScreen extends ConsumerStatefulWidget {
  const ResourceSlotsScreen({required this.resourceId, this.at, super.key});

  final String resourceId;
  final DateTime? at;

  @override
  ConsumerState<ResourceSlotsScreen> createState() =>
      _ResourceSlotsScreenState();
}

class _ResourceSlotsScreenState extends ConsumerState<ResourceSlotsScreen> {
  String? _day;
  bool _submitting = false;

  GridQuery get _query =>
      (resourceId: widget.resourceId, day: _day, at: widget.at);

  Future<void> _submit(
    Future<Object?> Function(BookingClient api) action,
  ) async {
    if (_submitting || !ref.read(networkStatusProvider)) return;
    setState(() => _submitting = true);
    try {
      await action(ref.read(campusApiProvider).booking);
      if (!mounted) return;
      ref.invalidate(myResourceBookingsProvider);
    } on Object catch (error) {
      if (!mounted) return;
      _showFailure(context, error);
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
        ref.invalidate(resourceSlotsProvider(_query));
      }
    }
  }

  Future<void> _book(ResourceSlot slot, int maxCount) async {
    final l10n = context.l10n;
    var count = 1;
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(l10n.bookingBook),
          content: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: l10n.bookingOneFewer,
                onPressed: count <= 1
                    ? null
                    : () => setDialogState(() => count--),
                icon: const Icon(Icons.remove),
              ),
              Flexible(child: Text(l10n.bookingSlotCount(count))),
              IconButton(
                tooltip: l10n.bookingOneMore,
                onPressed: count >= maxCount
                    ? null
                    : () => setDialogState(() => count++),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.bookingBack),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, count),
              child: Text(l10n.bookingConfirm),
            ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    await _submit(
      (api) => api.bookResourceSlot(
        resourceId: widget.resourceId,
        body: BookSlots(startsAt: slot.startsAt, slotCount: selected),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = resourceSlotsProvider(_query);
    final grid = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(
        title: Text(grid.value?.resource.name ?? l10n.bookingResources),
        actions: [
          IconButton(
            tooltip: l10n.bookingMine,
            icon: const Icon(Icons.event_available_outlined),
            onPressed: () => context.push(AppRoutes.myResourceBookings),
          ),
          IconButton(
            tooltip: l10n.bookingRefresh,
            icon: const Icon(Icons.refresh),
            onPressed: _submitting ? null : () => ref.invalidate(provider),
          ),
        ],
      ),
      body: grid.when(
        loading: _loading,
        error: (error, _) =>
            ApiErrorView(error: error, onRetry: () => ref.invalidate(provider)),
        data: (grid) => Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: l10n.bookingPreviousDay,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _submitting ? null : () => _shift(grid.day, -1),
                ),
                Expanded(
                  child: Text(
                    DateFormat.yMMMMd(l10n.localeName)
                        .format(DateTime.parse(grid.day)),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: l10n.bookingNextDay,
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _submitting ? null : () => _shift(grid.day, 1),
                ),
              ],
            ),
            Text(grid.resource.timezone, textAlign: TextAlign.center),
            const Divider(),
            Expanded(
              child: grid.slots.isEmpty
                  ? Center(child: Text(l10n.bookingNoSlots))
                  : ListView.builder(
                      itemCount: grid.slots.length,
                      itemBuilder: (context, index) => _slotTile(grid, index),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _shift(String day, int delta) {
    setState(() => _day = shiftBookingDay(day, delta));
  }

  Widget _slotTile(SlotGrid grid, int index) {
    final l10n = context.l10n;
    final slot = grid.slots[index];
    final timezone = grid.resource.timezone;
    final queue = switch (slot.queue) {
      final QueuePosition position => position,
      _ => null,
    };
    final expires = queue?.expiresAt;
    final label = switch (slot) {
      ResourceSlot(bookedByMe: true) => l10n.bookingReservedByYou,
      _ when expires != null => l10n.bookingOfferUntil(
        _time(context, expires, timezone),
      ),
      _ when queue != null => l10n.bookingQueuePosition(queue.position),
      ResourceSlot(available: true) => l10n.bookingAvailable,
      _ => l10n.bookingUnavailable,
    };
    return ListTile(
      title: Text(
        l10n.bookingTimeRange(
          _time(context, slot.startsAt, timezone),
          _time(context, slot.endsAt, timezone),
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              if (slot.available)
                TextButton(
                  onPressed: _submitting || !ref.watch(networkStatusProvider)
                      ? null
                      : () => _book(
                          slot,
                          consecutiveAvailableSlots(
                            grid.slots,
                            index,
                            grid.resource.consecutiveLimit,
                          ),
                        ),
                  child: Text(l10n.bookingBook),
                ),
              if (slot.canJoinWaitlist)
                TextButton(
                  onPressed: _submitting || !ref.watch(networkStatusProvider)
                      ? null
                      : () => _submit(
                          (api) => api.joinResourceSlotQueue(
                            resourceId: widget.resourceId,
                            body: SlotSelection(startsAt: slot.startsAt),
                          ),
                        ),
                  child: Text(l10n.bookingJoinQueue),
                ),
              if (queue != null && expires != null) ...[
                TextButton(
                  onPressed: _reply(slot, queue, QueueReplyDecision.accept),
                  child: Text(l10n.bookingAccept),
                ),
                TextButton(
                  onPressed: _reply(slot, queue, QueueReplyDecision.decline),
                  child: Text(l10n.bookingDecline),
                ),
              ] else if (queue != null)
                TextButton(
                  onPressed: _reply(slot, queue, QueueReplyDecision.leave),
                  child: Text(l10n.bookingLeaveQueue),
                ),
            ],
          ),
        ],
      ),
    );
  }

  VoidCallback? _reply(
    ResourceSlot slot,
    QueuePosition queue,
    QueueReplyDecision decision,
  ) {
    if (_submitting || !ref.watch(networkStatusProvider)) return null;
    return () => _submit(
      (api) => api.replyToResourceSlotQueue(
        resourceId: widget.resourceId,
        body: QueueReply(
          startsAt: slot.startsAt,
          entryId: queue.id,
          decision: decision,
        ),
      ),
    );
  }
}

class MyResourceBookingsScreen extends ConsumerStatefulWidget {
  const MyResourceBookingsScreen({super.key});

  @override
  ConsumerState<MyResourceBookingsScreen> createState() =>
      _MyResourceBookingsScreenState();
}

class _MyResourceBookingsScreenState
    extends ConsumerState<MyResourceBookingsScreen> {
  bool _submitting = false;

  Future<void> _cancel(String id) async {
    if (_submitting || !ref.read(networkStatusProvider)) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.bookingCancel),
        content: Text(l10n.bookingCancelConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.bookingBack),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.bookingCancel),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !ref.read(networkStatusProvider)) {
      return;
    }
    setState(() => _submitting = true);
    try {
      await ref
          .read(campusApiProvider)
          .booking
          .cancelResourceBooking(bookingId: id);
      if (!mounted) return;
      ref.invalidate(resourceSlotsProvider);
    } on Object catch (error) {
      if (!mounted) return;
      _showFailure(context, error);
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
        ref.invalidate(myResourceBookingsProvider);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final bookings = ref.watch(myResourceBookingsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.bookingMine)),
      body: SavedDataView(
        area: 'snapshot:resource-bookings',
        child: bookings.when(
          loading: _loading,
          error: (error, _) => ApiErrorView(
            error: error,
            onRetry: () => ref.invalidate(myResourceBookingsProvider),
          ),
          data: (result) {
            final items = [
              ...result.items.where((item) => item.canCancel).toList().reversed,
              ...result.items.where((item) => !item.canCancel),
            ];
            return items.isEmpty
                ? Center(child: Text(l10n.bookingNoBookings))
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return ListTile(
                        key: ValueKey(item.id),
                        title: Text(item.resourceName),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.bookingTimeRange(
                                _time(
                                  context,
                                  item.startsAt,
                                  item.timezone,
                                  includeDate: true,
                                ),
                                _time(context, item.endsAt, item.timezone),
                              ),
                            ),
                            if (item.cancelledAt != null)
                              Text(l10n.bookingCancelled)
                            else
                              AddToCalendar.booking(bookingId: item.id),
                            AssistantContextButton(
                              target: (
                                kind: AssistantContextKind.booking,
                                id: item.id,
                              ),
                            ),
                            if (item.canCancel)
                              TextButton(
                                onPressed:
                                    _submitting ||
                                        !ref.watch(networkStatusProvider)
                                    ? null
                                    : () => _cancel(item.id),
                                child: Text(l10n.bookingCancel),
                              ),
                          ],
                        ),
                      );
                    },
                  );
          },
        ),
      ),
    );
  }
}

Widget _loading() => const Center(child: CircularProgressIndicator());

String _time(
  BuildContext context,
  DateTime instant,
  String timezone, {
  bool includeDate = false,
}) => formatCityTime(
  instant,
  timezone: timezone,
  city: timezone,
  l10n: context.l10n,
  includeDate: includeDate,
  alwaysShowZone: includeDate,
  deviceLocation: includeDate ? null : cityLocation(timezone),
);

void _showFailure(BuildContext context, Object error) {
  final l10n = context.l10n;
  final message = switch (ApiFailure.from(error)) {
    ProblemFailure(code: ProblemCode.bookingSlotBusy) => l10n.bookingBusy,
    ProblemFailure(code: ProblemCode.bookingSlotLimit) => l10n.bookingLimit,
    ProblemFailure(code: ProblemCode.bookingInvalidSlot) => l10n.bookingInvalid,
    ProblemFailure(code: ProblemCode.bookingQueueFree) => l10n.bookingQueueFree,
    ProblemFailure(code: ProblemCode.bookingStarted) =>
      l10n.bookingAlreadyStarted,
    ProblemFailure(
      code: ProblemCode.bookingOfferMissing || ProblemCode.bookingQueueMissing,
    ) =>
      l10n.bookingOfferUnavailable,
    _ => apiFailureMessage(l10n, error),
  };
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
