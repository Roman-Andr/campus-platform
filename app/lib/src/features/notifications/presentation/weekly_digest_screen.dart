import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../forum/forum_screens.dart' show forumTopicPath;
import '../application/notifications.dart' show notificationsRetry;

final weeklyDigestProvider = FutureProvider.autoDispose
    .family<DigestOutput, String>((ref, id) {
      final cancel = CancelToken();
      ref.onDispose(cancel.cancel);
      return ref
          .watch(campusApiProvider)
          .weeklyDigest
          .getWeeklyDigest(digestId: id, cancelToken: cancel);
    }, retry: notificationsRetry);

class WeeklyDigestScreen extends ConsumerWidget {
  const WeeklyDigestScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final digest = ref.watch(weeklyDigestProvider(id));
    return EditorScaffold(
      title: l10n.weeklyDigestTitle,
      actions: const [],
      sections: digest.when(
        loading: () => [const Center(child: CircularProgressIndicator())],
        error: (error, _) => [
          StatePanel(
            title: l10n.weeklyDigestLoadFailed,
            description: apiFailureMessage(l10n, error),
            icon: Icons.error_outline,
            action: FilledButton.tonal(
              onPressed: () => ref.invalidate(weeklyDigestProvider(id)),
              child: Text(l10n.errorRetry),
            ),
          ),
        ],
        data: (data) => [
          _section(l10n, l10n.weeklyDigestEvents, [
            for (final entry in data.events)
              _listing(context, entry, data.timezone),
          ]),
          _section(l10n, l10n.weeklyDigestPurchases, [
            for (final entry in data.purchases)
              _listing(context, entry, data.timezone),
          ]),
          _section(l10n, l10n.weeklyDigestTopics, [
            for (final topic in data.topics)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(topic.title),
                subtitle: Text(l10n.weeklyDigestReplies(topic.replies)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push<void>(forumTopicPath(topic.id)),
              ),
          ]),
        ],
      ),
    );
  }

  Widget _listing(BuildContext context, DigestEntry entry, String timezone) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(entry.title),
        subtitle: Text(
          formatCityTime(
            entry.at,
            timezone: timezone,
            city: timezone,
            l10n: context.l10n,
            includeDate: true,
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () =>
            context.push<void>('/listings/${Uri.encodeComponent(entry.id)}'),
      );

  Widget _section(AppLocalizations l10n, String title, List<Widget> entries) =>
      FormSection(
        title: title,
        child: entries.isEmpty
            ? Text(l10n.weeklyDigestEmptySection)
            : Column(children: entries),
      );
}
