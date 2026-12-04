import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../../profile/application/my_profile.dart';

final skillMatchesProvider = AsyncNotifierProvider.autoDispose
    .family<SkillMatches, PageSkillMatchOutput, bool>(
      SkillMatches.new,
      retry: (_, _) => null,
    );

// The dismissal can finish after the screen that started it closes.
final hideSkillMatchProvider = Provider<Future<void> Function(String)>(
  (ref) => (id) async {
    await ref.read(campusApiProvider).skillMatches.hideSkillMatch(matchId: id);
    if (ref.mounted) ref.invalidate(skillMatchesProvider);
  },
);

/// Holds the feed preview or the paged list for the current member.
class SkillMatches extends AsyncNotifier<PageSkillMatchOutput> {
  SkillMatches(this.preview);

  final bool preview;
  Object? _loadingMore;

  @override
  Future<PageSkillMatchOutput> build() async {
    _loadingMore = null;
    final status = ref.watch(authStatusProvider.select((state) => state.value));
    final (owner, city, _) = ref.watch(
      myProfileProvider.select((state) {
        final profile = state.value;
        return (profile?.id, profile?.cityId, profile?.accountType);
      }),
    );
    if (status != AuthenticationStatus.authenticated ||
        owner == null ||
        city == null) {
      return const PageSkillMatchOutput(items: [], nextPage: null);
    }
    return ref
        .watch(campusApiProvider)
        .skillMatches
        .listSkillMatches(preview: preview);
  }

  Future<void> more() async {
    final current = state.asData?.value;
    final cursor = current?.nextPage;
    if (preview || _loadingMore != null || current == null || cursor == null) {
      return;
    }
    final request = _loadingMore = Object();
    try {
      final next = await ref
          .read(campusApiProvider)
          .skillMatches
          .listSkillMatches(cursor: cursor);
      if (!ref.mounted || _loadingMore != request) return;
      state = AsyncData(
        PageSkillMatchOutput(
          items: {
            for (final item in [...current.items, ...next.items]) item.id: item,
          }.values.toList(),
          nextPage: next.nextPage,
        ),
      );
    } finally {
      if (_loadingMore == request) _loadingMore = null;
    }
  }
}
