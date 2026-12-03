import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../profile/application/my_profile.dart';
import '../application/complaints.dart';
import 'complaint_labels.dart';

class ComplaintsScreen extends ConsumerWidget {
  const ComplaintsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final user = profile.asData?.value;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.complaintsTitle),
          actions: [
            IconButton(
              onPressed: () => context.push(AppRoutes.appeals),
              icon: const Icon(Icons.gavel_outlined),
              tooltip: l.appealsTitle,
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: l.complaintsFiled),
              Tab(text: l.complaintsHidden),
            ],
          ),
        ),
        body: user == null
            ? switch (profile) {
                AsyncError(:final error) => ApiErrorView(
                  error: error,
                  onRetry: () => ref.invalidate(myProfileProvider),
                ),
                AsyncLoading() => const Center(
                  child: CircularProgressIndicator(),
                ),
                _ => Center(child: Text(l.errorForbidden)),
              }
            : TabBarView(
                key: ValueKey(user.id),
                children: [
                  _FiledComplaints(user: user),
                  _HiddenContent(user: user),
                ],
              ),
      ),
    );
  }
}

class _FiledComplaints extends ConsumerStatefulWidget {
  const _FiledComplaints({required this.user});

  final UserOutput user;

  @override
  ConsumerState<_FiledComplaints> createState() => _FiledComplaintsState();
}

class _FiledComplaintsState extends ConsumerState<_FiledComplaints> {
  final _cursors = <String?>[null];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    final provider = myComplaintsProvider((
      accountId: widget.user.id,
      cursor: _cursors.last,
    ));
    final reasons =
        ref.watch(complaintReasonsProvider(language)).value ?? const [];
    final reasonsById = {for (final reason in reasons) reason.id: reason.name};
    return _ActivityList(
      value: ref.watch(provider),
      onRefresh: () async {
        ref.invalidate(provider);
        await ref.read(provider.future);
      },
      onRetry: () {
        if (_cursors.length > 1) {
          setState(() => _cursors.removeRange(1, _cursors.length));
        }
        ref.invalidate(provider);
      },
      rows: (page) => [
        if (page.items.isEmpty) Text(l.complaintsFiledEmpty),
        for (final item in page.items)
          FormSection(
            title: complaintTargetLabel(l, item.targetType),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusLabel(
                  data: StatusViewData(
                    label: complaintStatusLabel(l, item.status),
                  ),
                ),
                if (reasonsById[item.reasonId] case final name?) Text(name),
                Text(l.complaintRule(item.rulesClause)),
                if (item.comment case final comment?) Text(comment),
                Text(l.complaintFiledAt(_time(l, widget.user, item.createdAt))),
                if (item.reviewedAt case final reviewed?)
                  Text(l.complaintReviewedAt(_time(l, widget.user, reviewed))),
              ],
            ),
          ),
        if (_cursors.length > 1 || page.nextPage != null)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (_cursors.length > 1)
                TextButton(
                  onPressed: () => setState(_cursors.removeLast),
                  child: Text(l.complaintsPrevious),
                ),
              if (page.nextPage case final next?)
                TextButton(
                  onPressed: () => setState(() => _cursors.add(next)),
                  child: Text(l.complaintsNext),
                ),
            ],
          ),
      ],
    );
  }
}

class _HiddenContent extends ConsumerWidget {
  const _HiddenContent({required this.user});

  final UserOutput user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = myHiddenContentProvider((
      accountId: user.id,
      language: Localizations.localeOf(context).languageCode,
    ));
    return _ActivityList(
      value: ref.watch(provider),
      onRefresh: () async {
        ref.invalidate(provider);
        await ref.read(provider.future);
      },
      onRetry: () => ref.invalidate(provider),
      rows: (items) => [
        if (items.isEmpty) Text(l.complaintsHiddenEmpty),
        for (final item in items)
          FormSection(
            title: complaintTargetLabel(l, item.targetType),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusLabel(
                  data: StatusViewData(
                    label: l.complaintStatusOpen,
                    tone: NoticeTone.warning,
                  ),
                ),
                Text(l.complaintHiddenAt(_time(l, user, item.hiddenAt))),
                for (final reason in item.reasons)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(reason.name),
                    subtitle: Text(l.complaintRule(reason.rulesClause)),
                  ),
                TextButton(
                  onPressed: () => context.push(
                    AppRoutes.appealsFor(
                      AppealTarget.contentHide,
                      caseId: item.caseId,
                    ),
                  ),
                  child: Text(l.appealsTitle),
                ),
                if (item.targetType == ComplaintTargetType.listing)
                  TextButton(
                    onPressed: () => context.push(
                      '/listings/${Uri.encodeComponent(item.targetId)}',
                    ),
                    child: Text(l.complaintOpenListing),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ActivityList<T> extends StatelessWidget {
  const _ActivityList({
    required this.value,
    required this.onRefresh,
    required this.onRetry,
    required this.rows,
  });

  final AsyncValue<T> value;
  final Future<void> Function() onRefresh;
  final VoidCallback onRetry;
  final List<Widget> Function(T) rows;

  @override
  Widget build(BuildContext context) => switch (value) {
    AsyncError(:final error) => ApiErrorView(
      error: error,
      message: complaintFailureMessage,
      onRetry: onRetry,
    ),
    AsyncValue(value: final items?) => RefreshIndicator(
      onRefresh: () async {
        try {
          await onRefresh();
        } on Object {
          // The failed refresh is displayed by the provider's error state.
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: CampusSpace.page,
        children: [
          for (final row in rows(items))
            Padding(
              padding: const EdgeInsets.only(bottom: CampusSpace.sm),
              child: row,
            ),
        ],
      ),
    ),
    _ => const Center(child: CircularProgressIndicator()),
  };
}

String _time(AppLocalizations l, UserOutput user, DateTime instant) {
  final timezone = user.cityTimezone ?? 'UTC';
  return formatCityTime(
    instant,
    timezone: timezone,
    city: timezone,
    l10n: l,
    includeDate: true,
  );
}
