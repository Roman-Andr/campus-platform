import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/skills.dart';

/// The two skill lists of the profile, "can" and "wants to learn", each
/// filled from the common tag reference; saved together.
class SkillsForm extends ConsumerWidget {
  const SkillsForm({
    required this.submitLabel,
    required this.onSaved,
    this.pageTitle,
    super.key,
  });

  final String submitLabel;

  /// Standalone profile editor title. Onboarding embeds the same form.
  final String? pageTitle;

  /// Called after the server saved the lists.
  final VoidCallback onSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skills = ref.watch(mySkillsProvider);
    final title = pageTitle;
    if (skills.hasValue) {
      return _SkillsEditor(
        initial: skills.value,
        submitLabel: submitLabel,
        onSaved: onSaved,
        pageTitle: title,
      );
    }
    final Widget status = skills.hasError
        ? ApiErrorView(
            error: skills.error!,
            onRetry: () => ref.invalidate(mySkillsProvider),
          )
        : const Center(child: CircularProgressIndicator());
    return title == null
        ? status
        : FlowScaffold(title: title, children: [status]);
  }
}

class _SkillsEditor extends ConsumerStatefulWidget {
  const _SkillsEditor({
    required this.initial,
    required this.submitLabel,
    required this.onSaved,
    required this.pageTitle,
  });

  final SkillsOutput? initial;
  final String submitLabel;
  final VoidCallback onSaved;
  final String? pageTitle;

  @override
  ConsumerState<_SkillsEditor> createState() => _SkillsEditorState();
}

class _SkillsEditorState extends ConsumerState<_SkillsEditor> {
  late List<SkillTagOutput> _can = [...?widget.initial?.can];
  late List<SkillTagOutput> _wants = [...?widget.initial?.wants];
  var _busy = false;
  String? _error;

  Future<void> _add(bool can) async {
    final chosen = can ? _can : _wants;
    final tag = await showModalBottomSheet<SkillTagOutput>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: CampusMotion.modalStyle(context),
      builder: (context) =>
          SkillSearchSheet(exclude: {for (final tag in chosen) tag.id}),
    );
    if (tag == null || !mounted) return;
    setState(() => can ? _can = [..._can, tag] : _wants = [..._wants, tag]);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(mySkillsProvider.notifier).save(can: _can, wants: _wants);
      if (mounted) widget.onSaved();
    } on Object catch (error) {
      if (!mounted) return;
      final l10n = context.l10n;
      final outdated = switch (ApiFailure.from(error)) {
        ProblemFailure(:final fieldErrors) => fieldErrors.any(
          (field) => field.code == 'not_found',
        ),
        _ => false,
      };
      setState(
        () => _error = outdated
            ? l10n.profileSkillsUnavailable
            : apiFailureMessage(l10n, error),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    final sections = <Widget>[
      _SkillSection(
        key: const Key('skills-can'),
        title: l10n.profileSkillsCan,
        tags: _can,
        enabled: !_busy,
        onAdd: () => unawaited(_add(true)),
        onRemove: (tag) => setState(
          () => _can = [..._can.where((other) => other.id != tag.id)],
        ),
      ),
      _SkillSection(
        key: const Key('skills-wants'),
        title: l10n.profileSkillsWants,
        tags: _wants,
        enabled: !_busy,
        onAdd: () => unawaited(_add(false)),
        onRemove: (tag) => setState(
          () => _wants = [..._wants.where((other) => other.id != tag.id)],
        ),
      ),
      if (error != null)
        InlineNotice(
          key: const Key('skills-error'),
          message: error,
          tone: NoticeTone.error,
        ),
    ];
    final save = BusyAction(
      key: const Key('skills-save'),
      busy: _busy,
      onPressed: () => unawaited(_save()),
      label: widget.submitLabel,
    );
    if (widget.pageTitle case final title?) {
      return FlowScaffold(
        title: title,
        pinFooter: true,
        footer: [save],
        children: sections,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.md,
      children: [
        ...sections,
        Padding(
          padding: const EdgeInsets.only(top: CampusSpace.sm),
          child: save,
        ),
      ],
    );
  }
}

class _SkillSection extends StatelessWidget {
  const _SkillSection({
    required this.title,
    required this.tags,
    required this.enabled,
    required this.onAdd,
    required this.onRemove,
    super.key,
  });

  final String title;
  final List<SkillTagOutput> tags;
  final bool enabled;
  final VoidCallback onAdd;
  final ValueChanged<SkillTagOutput> onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FormSection(
      title: title,
      child: Wrap(
        spacing: CampusSpace.sm,
        runSpacing: CampusSpace.sm,
        children: [
          for (final tag in tags)
            InputChip(
              key: Key('skill-${tag.code}'),
              label: Text(tag.name),
              deleteButtonTooltipMessage: l10n.profileSkillRemove(tag.name),
              onDeleted: enabled ? () => onRemove(tag) : null,
            ),
          ActionChip(
            key: const Key('skills-add'),
            avatar: const Icon(Icons.add),
            label: Text(l10n.profileSkillsAdd),
            onPressed: enabled ? onAdd : null,
          ),
        ],
      ),
    );
  }
}

/// Search of the skill tag reference by the beginning of a name; pops the
/// chosen tag.
class SkillSearchSheet extends ConsumerStatefulWidget {
  const SkillSearchSheet({this.exclude = const {}, super.key});

  /// Ids of tags already chosen; they are not offered.
  final Set<String> exclude;

  @override
  ConsumerState<SkillSearchSheet> createState() => _SkillSearchSheetState();
}

class _SkillSearchSheetState extends ConsumerState<SkillSearchSheet> {
  var _query = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _query = text.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final results = ref.watch(skillTagSearchProvider(_query));
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            TextField(
              key: const Key('skills-search'),
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.profileSkillsSearch,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: _search,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: switch (results) {
                AsyncValue(:final error?, hasValue: false) => ApiErrorView(
                  error: error,
                  onRetry: () => ref.invalidate(skillTagSearchProvider(_query)),
                ),
                AsyncValue(value: final tags?) => () {
                  final offered = [
                    for (final tag in tags)
                      if (!widget.exclude.contains(tag.id)) tag,
                  ];
                  if (offered.isEmpty) {
                    return Center(child: Text(l10n.profileSkillsNotFound));
                  }
                  return ListView(
                    children: [
                      for (final tag in offered)
                        ListTile(
                          key: Key('skill-option-${tag.code}'),
                          title: Text(tag.name),
                          onTap: () => Navigator.of(context).pop(tag),
                        ),
                    ],
                  );
                }(),
                _ => const Center(child: CircularProgressIndicator()),
              },
            ),
          ],
        ),
      ),
    );
  }
}
