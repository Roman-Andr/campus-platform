import 'package:drift/drift.dart' hide Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/network_status.dart';
import '../auth/auth_session.dart';
import '../database/offline_snapshot.dart';
import '../design_system/components/components.dart';
import '../l10n/l10n.dart';

final _savedAtProvider = StreamProvider.autoDispose.family<DateTime?, String>((
  ref,
  area,
) async* {
  final status = ref.watch(authStatusProvider).value;
  final db = ref.watch(offlineCacheDatabaseProvider);
  if (db == null || status != AuthenticationStatus.authenticated) return;
  final owner = await ref.watch(authStorageProvider).cacheNamespace();
  yield* (db.select(db.listingFeeds)
        ..where((row) => row.owner.equals(owner) & row.area.equals(area)))
      .watchSingleOrNull()
      .map((row) => row?.savedAt);
});

class SavedDataNotice extends ConsumerWidget {
  const SavedDataNotice({
    required this.area,
    this.showWithoutDate = true,
    super.key,
  });

  final String? area;
  final bool showWithoutDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final time = area == null ? null : ref.watch(_savedAtProvider(area!)).value;
    if (time == null && !showWithoutDate) return const SizedBox.shrink();
    final l10n = context.l10n;
    return InlineNotice(
      message: time == null
          ? l10n.savedCopy
          : l10n.offlineSavedAt(
              DateFormat.yMMMd(l10n.localeName).add_jm().format(time.toLocal()),
            ),
      tone: NoticeTone.warning,
    );
  }
}

/// Adds a timestamp on a saved detail view without replacing its child on
/// reconnect. The surrounding app shell provides the offline announcement.
class SavedDataView extends ConsumerWidget {
  const SavedDataView({required this.area, required this.child, super.key});

  final String area;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      if (!ref.watch(networkStatusProvider))
        SavedDataNotice(area: area, showWithoutDate: false)
      else
        const SizedBox.shrink(),
      Expanded(child: child),
    ],
  );
}
