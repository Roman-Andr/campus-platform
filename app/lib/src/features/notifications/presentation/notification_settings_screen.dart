import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../../profile/presentation/telegram_bot_tile.dart';
import '../application/notification_settings.dart';
import '../application/push_permission.dart';
import '../application/web_push_runtime.dart';
import 'notification_settings_labels.dart';

/// Account delivery preferences, or the preference for a single chat.
class NotificationSettingsScreen extends ConsumerStatefulWidget {
  const NotificationSettingsScreen({this.chatId, super.key});

  final String? chatId;

  @override
  ConsumerState<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends ConsumerState<NotificationSettingsScreen>
    with WidgetsBindingObserver {
  final _types = <String, bool>{};
  final _browserTypes = <String, bool>{};
  bool? _quietEnabled;
  TimeOfDay? _start;
  TimeOfDay? _end;
  bool? _muted;
  bool? _digestInApp;
  bool? _digestEmail;
  DigestEmailLanguage? _digestLanguage;
  bool _pickingTime = false;
  bool _saving = false;
  bool _saved = false;
  Object? _saveError;

  bool get _dirty =>
      _types.isNotEmpty ||
      _browserTypes.isNotEmpty ||
      _quietEnabled != null ||
      _start != null ||
      _end != null ||
      _muted != null ||
      _digestInApp != null ||
      _digestEmail != null ||
      _digestLanguage != null;

  NotificationSettingsController get _controller =>
      ref.read(notificationSettingsProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (widget.chatId == null) ref.invalidate(pushPermissionProvider);
    if (!_dirty && !_pickingTime) unawaited(_controller.reload());
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _saveError = null;
    _saved = false;
  });

  void _clearDraft() {
    _types.clear();
    _browserTypes.clear();
    _quietEnabled = null;
    _start = null;
    _end = null;
    _muted = null;
    _digestInApp = null;
    _digestEmail = null;
    _digestLanguage = null;
  }

  Future<void> _pickTime({
    required bool start,
    required TimeOfDay initial,
    required TimeOfDay confirmed,
  }) async {
    _pickingTime = true;
    try {
      final time = await showTimePicker(
        context: context,
        initialTime: initial,
        helpText: start
            ? context.l10n.notificationSettingsStart
            : context.l10n.notificationSettingsEnd,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );
      if (!mounted || time == null) return;
      _edit(() {
        if (start) {
          _start = time == confirmed ? null : time;
        } else {
          _end = time == confirmed ? null : time;
        }
      });
    } finally {
      _pickingTime = false;
    }
  }

  Future<void> _save(NotificationSettingsOutput current) async {
    final muted = _muted;
    final hasQuietChanges =
        _quietEnabled != null || _start != null || _end != null;
    final mutedChatIds = muted == null
        ? null
        : _updatedMutes(current.mutedChatIds, widget.chatId!, muted);
    final patch = NotificationSettingsPatch(
      version: current.version,
      types: _types.isEmpty ? null : Map.of(_types),
      browserTypes: _browserTypes.isEmpty ? null : Map.of(_browserTypes),
      quietHours: hasQuietChanges
          ? QuietHoursPatch(
              enabled: _quietEnabled,
              start: _wallTime(_start),
              end: _wallTime(_end),
            )
          : null,
      mutedChatIds: mutedChatIds,
      digestInApp: _digestInApp,
      digestEmail: _digestEmail,
      digestEmailLocale: switch (_digestLanguage) {
        final language? =>
          NotificationSettingsPatchDigestEmailLocaleDigestEmailLanguage(
            language,
          ),
        null => null,
      },
    );
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _controller.save(patch);
      if (!mounted) return;
      setState(() {
        _clearDraft();
        _saved = true;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _saveError = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final titleStyle = Theme.of(context).textTheme.headlineSmall;
    final chatId = widget.chatId;
    final title = chatId == null
        ? l10n.notificationSettingsTitle
        : l10n.notificationSettingsChatTitle;
    final pushAllowed = chatId == null
        ? ref.watch(pushPermissionProvider).value
        : null;
    final value = ref.watch(notificationSettingsProvider);
    ref.listen(notificationSettingsProvider, (previous, next) {
      if (next.value case (:final settings, busy: false)) {
        final before = previous?.value?.settings;
        if (before?.version != settings.version ||
            before?.timezone != settings.timezone) {
          _clearDraft();
          _saved = false;
        }
      }
    });

    final error = _saveError;
    final current = value.value?.settings;
    if (current == null || value.isLoading) {
      final loadError = value.error;
      return FlowScaffold(
        title: title,
        titleStyle: titleStyle,
        children: [
          if (loadError == null || value.isLoading)
            const LinearProgressIndicator()
          else
            StatePanel(
              title: l10n.notificationSettingsLoadFailed,
              description: notificationSettingsFailure(l10n, loadError),
              icon: Icons.error_outline,
              action: FilledButton.tonal(
                onPressed: () => unawaited(_controller.reload()),
                child: Text(l10n.errorRetry),
              ),
            ),
        ],
      );
    }

    final busy = value.value!.busy || _saving;
    final quiet = current.quietHours;
    final currentStart = _parseWallTime(quiet.start);
    final currentEnd = _parseWallTime(quiet.end);
    final start = _start ?? currentStart;
    final end = _end ?? currentEnd;
    final invalid = (_start != null || _end != null) && start == end;

    return EditorScaffold(
      title: title,
      titleInBody: true,
      titleStyle: titleStyle,
      sections: [
        if (chatId != null)
          _chatSection(l10n, current.mutedChatIds.contains(chatId), busy)
        else ...[
          _quietSection(
            context,
            current,
            busy: busy,
            currentStart: currentStart,
            currentEnd: currentEnd,
            start: start,
            end: end,
            invalid: invalid,
          ),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.notifications_off_outlined),
              title: Text(l10n.notificationSettingsMutedChats),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                if (!_dirty) unawaited(_controller.reload());
                unawaited(context.push<void>(AppRoutes.mutedChats));
              },
            ),
          ),
          if (pushAllowed != null)
            FormSection(
              title: l10n.notificationSettingsThisDevice,
              child: pushAllowed
                  ? ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.phone_android_outlined),
                      title: Text(l10n.notificationSettingsPushAllowed),
                    )
                  : InlineNotice(
                      message: l10n.notificationSettingsPushBlocked,
                      tone: NoticeTone.warning,
                    ),
            ),
          _browserSection(l10n, current.browserTypes, busy),
          _typesSection(l10n, current.types, busy),
          _digestSection(l10n, current, busy),
        ],
      ],
      actions: [
        if (error != null)
          InlineNotice(
            message: l10n.notificationSettingsSaveFailed(
              notificationSettingsFailure(l10n, error),
            ),
            tone: NoticeTone.error,
          )
        else if (_saved)
          InlineNotice(
            message: l10n.notificationSettingsSaved,
            tone: NoticeTone.success,
          ),
        SizedBox(
          width: CampusGeometry.readingWidth,
          child: BusyAction(
            label: error != null && _dirty
                ? l10n.errorRetry
                : l10n.notificationSettingsSave,
            busy: _saving,
            onPressed: busy || !_dirty || invalid
                ? null
                : () => unawaited(_save(current)),
          ),
        ),
      ],
    );
  }

  Widget _digestSection(
    AppLocalizations l10n,
    NotificationSettingsOutput current,
    bool busy,
  ) {
    final confirmedLanguage = switch (current.digestEmailLocale) {
      NotificationSettingsOutputDigestEmailLocaleDigestEmailLanguage(
        value: final DigestEmailLanguageKnown language,
      ) =>
        language,
      _ => null,
    };
    final emailEnabled = _digestEmail ?? current.digestEmail;
    return FormSection(
      title: l10n.weeklyDigestTitle,
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.weeklyDigestInApp),
            value: _digestInApp ?? current.digestInApp,
            onChanged: busy
                ? null
                : (value) => _edit(() {
                    _digestInApp = value == current.digestInApp ? null : value;
                  }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.weeklyDigestEmail),
            value: emailEnabled,
            onChanged: busy
                ? null
                : (value) => _edit(() {
                    _digestEmail = value == current.digestEmail ? null : value;
                  }),
          ),
          InputDecorator(
            decoration: InputDecoration(
              labelText: l10n.weeklyDigestEmailLanguage,
            ),
            child: DropdownButton<DigestEmailLanguage>(
              isExpanded: true,
              underline: const SizedBox.shrink(),
              value: _digestLanguage ?? confirmedLanguage,
              items: [
                DropdownMenuItem(
                  value: DigestEmailLanguage.ru,
                  child: Text(l10n.settingsLanguageRussian),
                ),
                DropdownMenuItem(
                  value: DigestEmailLanguage.en,
                  child: Text(l10n.settingsLanguageEnglish),
                ),
              ],
              onChanged: busy || !emailEnabled
                  ? null
                  : (value) => _edit(() {
                      _digestLanguage = value == confirmedLanguage
                          ? null
                          : value;
                    }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chatSection(AppLocalizations l10n, bool confirmed, bool busy) =>
      FormSection(
        title: l10n.notificationSettingsChatSection,
        description: l10n.notificationSettingsChatDescription,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.notifications_off_outlined),
          title: Text(l10n.notificationSettingsMute),
          value: _muted ?? confirmed,
          onChanged: busy
              ? null
              : (value) =>
                    _edit(() => _muted = value == confirmed ? null : value),
        ),
      );

  Widget _typesSection(
    AppLocalizations l10n,
    Map<String, bool> confirmed,
    bool busy,
  ) => FormSection(
    title: l10n.notificationSettingsTypes,
    description: l10n.notificationSettingsTypesDescription,
    child: Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_outlined),
          title: Text(l10n.notificationSettingsInboxChannel),
          subtitle: Text(l10n.notificationSettingsInboxChannelDescription),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.phone_android_outlined),
          title: Text(l10n.notificationSettingsPushConsent),
          subtitle: Text(l10n.notificationSettingsPushConsentDescription),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(AppRoutes.consents),
        ),
        if (ref.watch(myProfileProvider).value case final user?)
          TelegramBotTile(key: ValueKey(user.id), userId: user.id),
        const Divider(),
        for (final entry in confirmed.entries)
          SwitchListTile(
            key: ValueKey(entry.key),
            contentPadding: EdgeInsets.zero,
            title: Text(notificationTypeLabel(l10n, entry.key)),
            value: _types[entry.key] ?? entry.value,
            onChanged: busy
                ? null
                : (value) => _edit(() {
                    if (value == entry.value) {
                      _types.remove(entry.key);
                    } else {
                      _types[entry.key] = value;
                    }
                  }),
          ),
      ],
    ),
  );

  Widget _browserSection(
    AppLocalizations l10n,
    Map<String, bool> confirmed,
    bool busy,
  ) {
    final runtime = ref.watch(webPushRuntimeProvider);
    return FormSection(
      title: l10n.notificationSettingsBrowser,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (runtime != null)
            ValueListenableBuilder(
              valueListenable: runtime,
              builder: (context, status, child) => switch (status) {
                WebPushStatus.loading => const LinearProgressIndicator(),
                WebPushStatus.unavailable => Text(
                  l10n.notificationSettingsBrowserUnavailable,
                ),
                WebPushStatus.blocked => Text(
                  l10n.notificationSettingsBrowserBlocked,
                ),
                WebPushStatus.on => OutlinedButton(
                  onPressed: runtime.disable,
                  child: Text(l10n.notificationSettingsBrowserDisable),
                ),
                WebPushStatus.failed => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.notificationSettingsBrowserFailed),
                    TextButton(
                      onPressed: runtime.retry,
                      child: Text(l10n.errorRetry),
                    ),
                  ],
                ),
                WebPushStatus.off => FilledButton.tonal(
                  onPressed: runtime.enable,
                  child: Text(l10n.notificationSettingsBrowserEnable),
                ),
              },
            )
          else if (kIsWeb)
            Text(l10n.notificationSettingsBrowserUnsupported),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(l10n.notificationSettingsBrowserTypes),
            subtitle: Text(l10n.notificationSettingsBrowserTypesDescription),
            children: [
              for (final entry in confirmed.entries)
                SwitchListTile(
                  key: ValueKey('browser:${entry.key}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(notificationTypeLabel(l10n, entry.key)),
                  value: _browserTypes[entry.key] ?? entry.value,
                  onChanged: busy
                      ? null
                      : (value) => _edit(() {
                          if (value == entry.value) {
                            _browserTypes.remove(entry.key);
                          } else {
                            _browserTypes[entry.key] = value;
                          }
                        }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _quietSection(
    BuildContext context,
    NotificationSettingsOutput current, {
    required bool busy,
    required TimeOfDay currentStart,
    required TimeOfDay currentEnd,
    required TimeOfDay start,
    required TimeOfDay end,
    required bool invalid,
  }) {
    final l10n = context.l10n;
    final confirmed = current.quietHours.enabled;
    final enabled = _quietEnabled ?? confirmed;
    final format = DateFormat.Hm(l10n.localeName);
    final startText = format.format(
      DateTime.utc(2000, 1, 1, start.hour, start.minute),
    );
    final endText = format.format(
      DateTime.utc(2000, 1, 1, end.hour, end.minute),
    );
    return FormSection(
      title: l10n.notificationSettingsQuiet,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.bedtime_outlined),
            title: Text(l10n.notificationSettingsQuietEnabled),
            value: enabled,
            onChanged: busy
                ? null
                : (value) => _edit(() {
                    _quietEnabled = value == confirmed ? null : value;
                    if (!value) {
                      _start = null;
                      _end = null;
                    }
                  }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule),
            title: Text(l10n.notificationSettingsStart),
            subtitle: Text(startText),
            trailing: const Icon(Icons.chevron_right),
            enabled: enabled && !busy,
            onTap: enabled && !busy
                ? () => unawaited(
                    _pickTime(
                      start: true,
                      initial: start,
                      confirmed: currentStart,
                    ),
                  )
                : null,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule),
            title: Text(l10n.notificationSettingsEnd),
            subtitle: Text(
              end.isBefore(start)
                  ? l10n.notificationSettingsNextDay(endText)
                  : endText,
            ),
            trailing: const Icon(Icons.chevron_right),
            enabled: enabled && !busy,
            onTap: enabled && !busy
                ? () => unawaited(
                    _pickTime(
                      start: false,
                      initial: end,
                      confirmed: currentEnd,
                    ),
                  )
                : null,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.public),
            title: Text(
              l10n.notificationSettingsZone(_zoneLabel(current.timezone)),
            ),
          ),
          if (invalid)
            InlineNotice(
              message: l10n.notificationSettingsEqualTimes,
              tone: NoticeTone.error,
            ),
          const SizedBox(height: CampusSpace.sm),
          InlineNotice(message: l10n.notificationSettingsQuietDescription),
        ],
      ),
    );
  }
}

List<String> _updatedMutes(List<String> confirmed, String chatId, bool mute) {
  final ids = confirmed.toSet();
  if (mute) {
    ids.add(chatId);
  } else {
    ids.remove(chatId);
  }
  return ids.toList()..sort();
}

// These are daily wall-clock times. No device offset or date goes on the wire.
TimeOfDay _parseWallTime(String value) => TimeOfDay(
  hour: int.parse(value.substring(0, 2)),
  minute: int.parse(value.substring(3, 5)),
);

String? _wallTime(TimeOfDay? time) => time == null
    ? null
    : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00';

String _zoneLabel(String timezone) {
  try {
    final now = tz.TZDateTime.now(cityLocation(timezone));
    return '$timezone (${utcOffset(now.timeZoneOffset)})';
  } on tz.LocationNotFoundException {
    return timezone;
  }
}
