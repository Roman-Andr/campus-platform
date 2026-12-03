import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure_message.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../profile/application/my_profile.dart';
import '../application/calendar_subscription.dart';

class CalendarSubscriptionScreen extends ConsumerWidget {
  const CalendarSubscriptionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profile = ref.watch(myProfileProvider);
    if (profile.value case final user?) {
      return _CalendarSettings(key: ValueKey(user.id), userId: user.id);
    }
    return FlowScaffold(
      title: l10n.calendarSubscriptionTitle,
      children: [
        if (profile.isLoading)
          const Center(child: CircularProgressIndicator())
        else
          InlineNotice(
            message: l10n.errorRequest,
            tone: NoticeTone.warning,
            action: TextButton(
              onPressed: () => ref.invalidate(myProfileProvider),
              child: Text(l10n.errorRetry),
            ),
          ),
      ],
    );
  }
}

class _CalendarSettings extends ConsumerStatefulWidget {
  const _CalendarSettings({required this.userId, super.key});

  final String userId;

  @override
  ConsumerState<_CalendarSettings> createState() => _CalendarSettingsState();
}

class _CalendarSettingsState extends ConsumerState<_CalendarSettings> {
  final _cancel = CancelToken();
  final _keys = MutationKeys();
  CalendarSubscription? _subscription;
  Object? _error;
  bool _busy = true;

  CalendarSubscriptionRepository get _repository =>
      ref.read(calendarSubscriptionRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) _error = error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _perform(() async {
    _subscription = await _repository.read(widget.userId, _cancel);
  });

  Future<void> _rotate() => _perform(() async {
    const intent = 'rotate-calendar-feed';
    _subscription = await _repository.rotate(
      widget.userId,
      _keys.of(intent),
      _cancel,
    );
    _keys.done(intent);
  });

  Future<void> _disable() => _perform(() async {
    const intent = 'disable-calendar-feed';
    await _repository.disable(widget.userId, _keys.of(intent), _cancel);
    _subscription = (generation: null, url: null);
    _keys.done(intent);
  });

  Future<void> _copy(String url) => _perform(() async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.calendarLinkCopied)));
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final subscription = _subscription;
    final active = subscription?.generation != null;
    final url = subscription?.url;
    return FlowScaffold(
      title: l10n.calendarSubscriptionTitle,
      children: [
        Text(l10n.calendarSubscriptionHelp),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          InlineNotice(
            message: apiFailureMessage(l10n, error),
            tone: NoticeTone.warning,
            action: subscription == null
                ? TextButton(onPressed: _load, child: Text(l10n.errorRetry))
                : null,
          ),
        if (subscription != null) ...[
          Text(
            active
                ? l10n.calendarSubscriptionActive
                : l10n.calendarSubscriptionDisabled,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (active && url == null) Text(l10n.calendarLinkUnavailable),
          if (url != null)
            FilledButton.icon(
              onPressed: _busy ? null : () => _copy(url),
              icon: const Icon(Icons.content_copy),
              label: Text(l10n.calendarCopyLink),
            ),
          Wrap(
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.sm,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _rotate,
                child: Text(
                  active ? l10n.calendarReplaceLink : l10n.calendarCreateLink,
                ),
              ),
              if (active)
                TextButton(
                  onPressed: _busy ? null : _disable,
                  child: Text(l10n.calendarDisableLink),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
