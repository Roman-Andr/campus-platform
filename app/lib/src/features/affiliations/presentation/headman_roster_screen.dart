import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../profile/application/my_profile.dart';
import '../application/affiliations.dart';
import '../domain/affiliation.dart';
import 'affiliation_labels.dart';

class HeadmanRosterScreen extends ConsumerStatefulWidget {
  const HeadmanRosterScreen({super.key});

  @override
  ConsumerState<HeadmanRosterScreen> createState() =>
      _HeadmanRosterScreenState();
}

class _HeadmanRosterScreenState extends ConsumerState<HeadmanRosterScreen> {
  AreaKind? _selected;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final viewer = profile.value;
    final city = viewer?.cityId;
    final scopes = [
      for (final kind in [AreaKind.dormitory, AreaKind.faculty])
        if (viewer?.isHeadmanOf(kind) ?? false)
          if (viewer?.confirmedAreaId(kind) case final id?)
            (kind: kind, areaId: id),
    ];
    final scope =
        scopes.where((scope) => scope.kind == _selected).firstOrNull ??
        scopes.firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(l.affiliationRoster)),
      body: profile.isLoading
          ? const Center(child: CircularProgressIndicator())
          : profile.hasError
          ? ApiErrorView(
              error: profile.error!,
              onRetry: () => ref.invalidate(myProfileProvider),
            )
          : scope == null
          ? Padding(
              padding: CampusSpace.page,
              child: InlineNotice(message: l.affiliationWrongArea),
            )
          : _RosterList(
              key: ValueKey(scope),
              scope: scope,
              heading: city == null
                  ? null
                  : _AreaHeading(scope: scope, city: city),
              selector: scopes.length < 2
                  ? null
                  : Wrap(
                      spacing: CampusSpace.sm,
                      children: [
                        for (final option in scopes)
                          ChoiceChip(
                            label: Text(affiliationAreaLabel(l, option.kind)),
                            selected: option == scope,
                            onSelected: (_) =>
                                setState(() => _selected = option.kind),
                          ),
                      ],
                    ),
            ),
    );
  }
}

class _AreaHeading extends ConsumerWidget {
  const _AreaHeading({required this.scope, required this.city});

  final AffiliationScope scope;
  final String city;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final directory = ref.watch(
      scope.kind == AreaKind.dormitory
          ? dormitoriesProvider(city)
          : facultiesProvider(city),
    );
    final place = directory.value
        ?.where((p) => p.id == scope.areaId)
        .firstOrNull;
    return SectionHeading(
      title: place?.name ?? affiliationAreaLabel(context.l10n, scope.kind),
    );
  }
}

class _RosterList extends ConsumerStatefulWidget {
  const _RosterList({
    required this.scope,
    this.heading,
    this.selector,
    super.key,
  });

  final AffiliationScope scope;
  final Widget? heading;
  final Widget? selector;

  @override
  ConsumerState<_RosterList> createState() => _RosterListState();
}

class _RosterListState extends ConsumerState<_RosterList> {
  bool _loadingMore = false;
  Object? _moreError;

  Future<void> _more() async {
    if (_loadingMore) return;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    try {
      await ref.read(affiliationMembersProvider(widget.scope).notifier).more();
    } catch (error) {
      if (mounted) setState(() => _moreError = error);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = affiliationMembersProvider(widget.scope);
    final page = ref.watch(provider);
    final moreError = _moreError;
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _moreError = null);
        ref.invalidate(provider);
        try {
          await ref.read(provider.future);
        } on Object {
          // The request failure is rendered below.
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: CampusSpace.page,
        children: [
          ?widget.selector,
          ?widget.heading,
          ...page.when(
            skipLoadingOnRefresh: false,
            loading: () => [const Center(child: CircularProgressIndicator())],
            error: (error, _) => [
              InlineNotice(
                tone: NoticeTone.error,
                message: affiliationFailureMessage(l, error),
                action: TextButton(
                  onPressed: () => ref.invalidate(provider),
                  child: Text(l.errorRetry),
                ),
              ),
            ],
            data: (page) => [
              if (page.items.isEmpty) Text(l.affiliationRosterEmpty),
              for (final member in page.items)
                ListTile(
                  key: ValueKey(member.id),
                  contentPadding: EdgeInsets.zero,
                  title: Text('${member.firstName} ${member.lastName}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push(AppRoutes.userProfileOf(member.id)),
                ),
              if (page.nextPage != null)
                if (moreError != null)
                  InlineNotice(
                    tone: NoticeTone.error,
                    message: affiliationFailureMessage(l, moreError),
                    action: TextButton(
                      onPressed: _more,
                      child: Text(l.errorRetry),
                    ),
                  )
                else
                  Center(
                    child: BusyAction(
                      label: l.listingsMore,
                      onPressed: _more,
                      busy: _loadingMore,
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}
