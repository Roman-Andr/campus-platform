import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/device_sessions.dart';

class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  bool _busy = false;
  Object? _error;

  Future<void> _revoke({SessionOutput? device, bool othersOnly = false}) async {
    final l10n = context.l10n;
    final title = othersOnly
        ? l10n.devicesEndOthers
        : device == null
        ? l10n.devicesSignOutAll
        : device.current
        ? l10n.devicesConfirmCurrent
        : l10n.devicesConfirmOne(device.deviceName ?? l10n.devicesUnknown);
    final description = othersOnly
        ? l10n.devicesConfirmOthers
        : device == null
        ? l10n.devicesConfirmAll
        : device.current
        ? l10n.devicesCurrentEffect
        : l10n.devicesOtherEffect;
    final confirmed = await showCampusDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(description),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.devicesCancel),
          ),
          FilledButton(
            key: const Key('confirm-revoke'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(othersOnly ? l10n.devicesEndOthers : l10n.signOut),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(endDeviceSessionsProvider)(
        device: device,
        othersOnly: othersOnly,
      );
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    try {
      ref.invalidate(deviceSessionsProvider);
      await ref.read(deviceSessionsProvider.future);
      if (mounted) setState(() => _error = null);
    } on Object {
      // The provider's error is rendered with the retained list.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final devices = ref.watch(deviceSessionsProvider);
    final error = _error ?? devices.error;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.devicesTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: switch (devices) {
              AsyncValue(value: final items?) => RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: CampusSpace.page,
                  children: [
                    if (error != null)
                      InlineNotice(
                        message: apiFailureMessage(l10n, error),
                        tone: NoticeTone.error,
                        action: devices.hasError
                            ? TextButton(
                                onPressed: _refresh,
                                child: Text(l10n.errorRetry),
                              )
                            : null,
                      ),
                    if (_busy || devices.isLoading)
                      const LinearProgressIndicator(),
                    if (items.isEmpty)
                      StatePanel(
                        title: l10n.devicesEmpty,
                        description: l10n.devicesEmptyHint,
                        icon: Icons.devices,
                      ),
                    for (final current in [true, false])
                      for (final device in items.where(
                        (device) => device.current == current,
                      ))
                        Padding(
                          key: _SessionKey(device.id),
                          padding: const EdgeInsets.only(
                            bottom: CampusSpace.sm,
                          ),
                          child: _DeviceCard(
                            name: device.deviceName ?? l10n.devicesUnknown,
                            platform: l10n.devicesPlatform(device.platform),
                            current: device.current,
                            signedInAt: device.signedInAt,
                            lastActiveAt: device.lastActiveAt,
                            onRevoke: _busy
                                ? null
                                : () => _revoke(device: device),
                          ),
                        ),
                    FilledButton.tonal(
                      key: const Key('revoke-others'),
                      onPressed:
                          _busy ||
                              devices.isLoading ||
                              !items.any((device) => !device.current)
                          ? null
                          : () => _revoke(othersOnly: true),
                      child: Text(l10n.devicesEndOthers),
                    ),
                    const SizedBox(height: CampusSpace.sm),
                    FilledButton.tonal(
                      key: const Key('revoke-all'),
                      onPressed: _busy ? null : _revoke,
                      child: Text(l10n.devicesSignOutAll),
                    ),
                  ],
                ),
              ),
              AsyncValue(:final error?) => ApiErrorView(
                error: error,
                onRetry: _refresh,
              ),
              _ => const CircularProgressIndicator(),
            },
          ),
        ),
      ),
    );
  }
}

class _SessionKey extends ValueKey<String> {
  const _SessionKey(super.value);

  @override
  String toString() => '[device session]';
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.name,
    required this.platform,
    required this.current,
    required this.signedInAt,
    required this.lastActiveAt,
    required this.onRevoke,
  });

  final String name;
  final String platform;
  final bool current;
  final DateTime signedInAt;
  final DateTime lastActiveAt;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String date(DateTime instant) =>
        DateFormat.yMd(l10n.localeName).add_Hm().format(instant.toLocal());
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.devices),
        title: Text(name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(platform),
            if (current)
              StatusLabel(data: StatusViewData(label: l10n.devicesCurrent)),
            Text(l10n.devicesSignedIn(date(signedInAt))),
            Text(l10n.devicesLastActive(date(lastActiveAt))),
          ],
        ),
        trailing: IconButton(
          tooltip: l10n.signOut,
          onPressed: onRevoke,
          icon: const Icon(Icons.logout),
        ),
      ),
    );
  }
}
