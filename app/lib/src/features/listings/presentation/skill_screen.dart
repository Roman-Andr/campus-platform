import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../points/domain/points.dart';
import '../../profile/application/my_profile.dart';
import '../application/listings.dart';
import '../application/service_listing_draft.dart';
import '../domain/skills.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_editor_sections.dart';
import 'components/listing_trust.dart';
import 'components/service_editor_draft.dart';
import 'components/service_points_fields.dart';
import 'listings_screens.dart' show listingFailureMessage, scopeName;

/// Composes the publication editor for a skill offer or learning request.
class CreateSkillScreen extends StatelessWidget {
  const CreateSkillScreen({this.initial, super.key});

  final ListingOutput? initial;

  @override
  Widget build(BuildContext context) => ServiceEditorEntry(
    entry: ['skill', ?initial?.id].join('/'),
    builder: (draft) => _SkillEditor(initial: initial, draft: draft),
  );
}

class _SkillEditor extends ConsumerStatefulWidget {
  const _SkillEditor({this.initial, this.draft});

  final ListingOutput? initial;
  final ServiceListingDraft? draft;

  @override
  ConsumerState<_SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends ConsumerState<_SkillEditor>
    with ServiceEditorDraftActions<_SkillEditor> {
  final _form = GlobalKey<FormState>();
  @override
  late final localDraft = widget.draft;
  Map<String, Object?> get _restored => localDraft?.restored ?? const {};
  late final _title = TextEditingController(
    text: _restored['title'] as String? ?? widget.initial?.title ?? '',
  );
  late final _description = TextEditingController(
    text:
        _restored['description'] as String? ??
        widget.initial?.description ??
        '',
  );
  late final _tagText = TextEditingController(
    text: _restored['tagText'] as String? ?? '',
  );
  late final _tags = [
    ...(_restored['tags'] as List<Object?>?)?.cast<String>() ??
        widget.initial?.tags ??
        const <String>[],
  ];
  late SkillFormat _format = switch (_restored['preferredFormat']) {
    final String value => SkillFormat.fromJson(value),
    _ => skillPreferredFormatOf(widget.initial) ?? SkillFormat.any,
  };
  late SkillDirection _direction = switch (_restored['direction']) {
    final String value => SkillDirection.fromJson(value),
    _ =>
      widget.initial == null
          ? SkillDirection.teach
          : skillDirectionOf(widget.initial!) ?? SkillDirection.teach,
  };
  late Visibility _scope = switch (_restored['scope']) {
    final String value => Visibility.fromJson(value),
    _ => widget.initial?.visibility ?? Visibility.city,
  };
  late Audience _audience = switch (_restored['audience']) {
    final String value => Audience.fromJson(value),
    _ => widget.initial?.audience ?? Audience.students,
  };
  late String? _categoryId =
      _restored['categoryId'] as String? ?? widget.initial?.categoryId;
  late final _trust = ListingTrustDraft(widget.initial);
  late bool _paid =
      _restored['paid'] as bool? ??
      (widget.initial?.pointsDurationMinutes != null);
  late final _pointsDuration = TextEditingController(
    text:
        _restored['pointsDuration'] as String? ??
        widget.initial?.pointsDurationMinutes?.toString() ??
        '',
  );

  @override
  void initState() {
    super.initState();
    if (_restored['trustMinimum'] case final String value) {
      _trust.minimum.text = value;
    }
    if (_restored['trustNoShows'] case final bool value) {
      _trust.noUncontestedNoShows = value;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _tagText.dispose();
    _trust.dispose();
    _pointsDuration.dispose();
    super.dispose();
  }

  @override
  Map<String, Object?> draftForm() => {
    'version': _restored['version'] ?? widget.initial?.version,
    'title': _title.text,
    'description': _description.text,
    'tags': _tags,
    'tagText': _tagText.text,
    'preferredFormat': _format.toJson(),
    'direction': _direction.toJson(),
    'scope': _scope.toJson(),
    'audience': _audience.toJson(),
    'categoryId': _categoryId,
    'paid': _paid,
    'pointsDuration': _pointsDuration.text,
    'trustMinimum': _trust.minimum.text,
    'trustNoShows': _trust.noUncontestedNoShows,
  };

  List<String> get _submissionTags => {
    ..._tags,
    if (_tagText.text.trim().isNotEmpty) _tagText.text.trim().toLowerCase(),
  }.toList();

  void _addTag() => setState(() {
    final tags = _submissionTags;
    _tags
      ..clear()
      ..addAll(tags);
    _tagText.clear();
    fieldErrors.remove('tags');
  });

  Future<void> _publish(SkillInput body) async {
    if (busy || !ref.read(networkStatusProvider)) return;
    final l = context.l10n;
    final initial = widget.initial;
    final viewer = ref.read(myProfileProvider).value;
    if (initial == null &&
        localDraft?.pending == null &&
        !listingEditorScopes(viewer).contains(body.visibility)) {
      setState(() => errorMessage = l.itemEditorUnavailableScope);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      busy = true;
      errorMessage = null;
      fieldErrors = {};
    });
    try {
      final publisher = ref.read(listingPublisherProvider);
      if (initial != null) {
        await publisher.edit(
          initial.id,
          ListingEdit(
            title: body.title,
            description: body.description,
            version: _restored['version'] as int? ?? initial.version,
            pointsDurationMinutes: body.pointsDurationMinutes ?? 0,
            categoryId: body.categoryId,
            tags: body.tags,
            preferredFormat: ListingEditPreferredFormatSkillFormat(
              body.preferredFormat,
            ),
            trustMinCompleted: _trust.minimumChange(initial),
            trustNoUncontestedNoShows: _trust.noShowsChange(initial),
          ),
        );
        await localDraft?.discard();
      } else if (localDraft case final draft?) {
        await draft.publish(
          form: draftForm(),
          body: body.toJson(),
          send: (json, options) => publisher.publishSkill(
            SkillInput.fromJson(json),
            options: options,
          ),
        );
      } else {
        await publisher.publishSkill(body);
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            initial == null ? l.skillPublished : l.serviceListingSaved,
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        errorMessage = error is ServiceDraftWriteFailure
            ? l.itemDraftWriteFailed
            : listingFailureMessage(l, error);
        fieldErrors = listingEditorFieldErrors(l, error);
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final editing = widget.initial != null;
    final online = ref.watch(networkStatusProvider);
    final pending = localDraft?.pendingBody;
    final user = ref.watch(myProfileProvider).value;
    final employee = user?.accountType == UserOutputAccountType.employee;
    final audience = employee ? Audience.community : _audience;
    final scopes = listingEditorScopes(user);
    final scope = scopes.contains(_scope) ? _scope : Visibility.city;
    final categories = ref.watch(nonFoodListingCategoriesProvider);
    final items =
        categories.whenOrNull(data: (items) => items) ??
        const <CategoryOutput>[];
    final canSubmit =
        !busy &&
        online &&
        user != null &&
        localDraft?.expired != true &&
        (items.isNotEmpty || pending != null);

    SkillInput? validatedInput() {
      FocusScope.of(context).unfocus();
      if (!validateListingEditor(_form)) return null;
      final categoryId = _categoryId;
      if (!items.any((item) => item.id == categoryId)) return null;
      return SkillInput(
        pointsDurationMinutes: _paid
            ? parsePointsDuration(_pointsDuration.text)
            : null,
        trustMinCompleted: _trust.minimumForCreation,
        trustNoUncontestedNoShows: _trust.noShowsForCreation,
        title: _title.text.trim(),
        description: _description.text.trim(),
        direction: _direction,
        tags: _submissionTags,
        preferredFormat: _format,
        visibility: _scope,
        audience: audience,
        categoryId: categoryId!,
      );
    }

    observeServiceDraft();
    return ListingEditorFrame(
      onDraftChanged: observeServiceDraft,
      form: _form,
      title: editing ? l.itemEditorEdit : l.skillCreateTitle,
      busy: busy || pending != null,
      sections: [
        if (!editing)
          FormSection(
            title: l.skillDirection,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: CampusSpace.sm,
              children: [
                Wrap(
                  spacing: CampusSpace.sm,
                  runSpacing: CampusSpace.xs,
                  children: [
                    for (final direction in [
                      SkillDirection.teach,
                      SkillDirection.learn,
                    ])
                      ChoiceChip(
                        label: Text(skillDirectionLabel(l, direction)),
                        selected: _direction == direction,
                        onSelected: (_) => setState(() {
                          _direction = direction;
                          fieldErrors.remove('direction');
                        }),
                      ),
                  ],
                ),
                if (fieldErrors['direction'] case final error?)
                  InlineNotice(message: error, tone: NoticeTone.error),
              ],
            ),
          ),
        ListingDetailsSection(
          editor: 'skill',
          title: _title,
          description: _description,
          titleLabel: l.listingTitle,
          descriptionLabel: l.listingDescription,
          fieldErrors: fieldErrors,
          onEdit: (field) {
            if (fieldErrors.containsKey(field)) {
              setState(() => fieldErrors.remove(field));
            }
          },
          category: listingEditorCategory(
            l,
            editor: 'skill',
            categories: categories,
            selected: _categoryId,
            error: fieldErrors['category_id'],
            onChanged: (value) => setState(() {
              _categoryId = value;
              fieldErrors.remove('category_id');
            }),
            onRetry: () => ref.invalidate(listingCategoriesProvider),
          ),
        ),
        FormSection(
          title: l.skillTags,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: CampusSpace.sm,
            children: [
              if (_tags.isNotEmpty)
                Wrap(
                  spacing: CampusSpace.sm,
                  children: [
                    for (final tag in _tags)
                      InputChip(
                        label: Text(tag),
                        onDeleted: () => setState(() {
                          _tags.remove(tag);
                          fieldErrors.remove('tags');
                        }),
                      ),
                  ],
                ),
              TextFormField(
                key: const Key('skill-tag'),
                controller: _tagText,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: l.skillAddTag,
                  errorText: fieldErrors['tags'],
                  suffixIcon: IconButton(
                    tooltip: l.skillAddTag,
                    onPressed: _addTag,
                    icon: const Icon(Icons.add),
                  ),
                ),
                onFieldSubmitted: (_) => _addTag(),
                onChanged: (_) {
                  if (fieldErrors.containsKey('tags')) {
                    setState(() => fieldErrors.remove('tags'));
                  }
                },
              ),
            ],
          ),
        ),
        FormSection(
          title: l.skillPreferredFormat,
          description: l.skillPreferredFormatHint,
          child: DropdownButtonFormField<SkillFormat>(
            key: const Key('skill-format'),
            initialValue: _format,
            isExpanded: true,
            decoration: InputDecoration(
              errorText: fieldErrors['preferred_format'],
            ),
            items: [
              for (final format in [
                SkillFormat.any,
                SkillFormat.inPerson,
                SkillFormat.online,
              ])
                DropdownMenuItem(
                  value: format,
                  child: Text(skillFormatLabel(l, format)),
                ),
            ],
            onChanged: (format) {
              if (format != null) {
                setState(() {
                  _format = format;
                  fieldErrors.remove('preferred_format');
                });
              }
            },
          ),
        ),
        if (!editing)
          ListingVisibilitySection(
            editor: 'skill',
            scope: scope,
            scopes: scopes,
            audience: audience,
            fieldErrors: fieldErrors,
            onScopeChanged: (value) => setState(() {
              _scope = value ?? _scope;
              fieldErrors.remove('visibility');
            }),
            onAudienceChanged: employee
                ? null
                : (value) => setState(() {
                    _audience = value ?? _audience;
                    fieldErrors.remove('audience');
                  }),
          ),
        ServicePointsFields(
          paid: _paid,
          duration: _pointsDuration,
          onChanged: (paid) => setState(() => _paid = paid),
        ),
        ListingTrustFields(draft: _trust),
      ],
      actions: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ServiceDraftNotice(
            draft: localDraft,
            online: online,
            busy: busy,
            onDiscard: discardServiceDraft,
          ),
          ListingEditorActions(
            publishKey: const Key('skill-publish'),
            publishLabel: pending != null
                ? l.errorRetry
                : errorMessage != null
                ? l.errorRetry
                : editing
                ? l.serviceListingSave
                : l.listingPublish,
            busy: busy,
            onSaveLocal: localDraft != null && pending == null
                ? saveServiceDraft
                : null,
            error: errorMessage == null
                ? null
                : InlineNotice(
                    key: const Key('skill-error'),
                    message: errorMessage!,
                    tone: NoticeTone.error,
                  ),
            onPublish: canSubmit
                ? () async {
                    final body = pending == null
                        ? validatedInput()
                        : SkillInput.fromJson(pending);
                    if (body != null) await _publish(body);
                  }
                : null,
            onPreview: canSubmit && pending == null
                ? () async {
                    if (validatedInput() case final body?) {
                      await showListingPreview(
                        context,
                        title: body.title,
                        description: body.description,
                        details: [
                          (
                            l.skillDirection,
                            skillDirectionLabel(l, body.direction),
                          ),
                          (
                            l.listingCategory,
                            items
                                .firstWhere(
                                  (item) => item.id == body.categoryId,
                                )
                                .name,
                          ),
                          if (body.tags case final tags? when tags.isNotEmpty)
                            (l.skillTags, tags.join(', ')),
                          (
                            l.skillPreferredFormat,
                            skillFormatLabel(l, body.preferredFormat),
                          ),
                          (l.listingScope, scopeName(l, body.visibility)),
                          (
                            l.listingAudience,
                            listingEditorAudience(l, body.audience),
                          ),
                          (
                            l.listingEditorTerms,
                            switch (body.pointsDurationMinutes) {
                              final minutes? => l.pointsTerms(
                                formatPoints(l, minutes / 60),
                              ),
                              null => l.pointsModeFree,
                            },
                          ),
                        ],
                      );
                    }
                  }
                : null,
          ),
        ],
      ),
    );
  }
}
