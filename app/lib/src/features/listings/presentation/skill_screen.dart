import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../profile/application/my_profile.dart';
import '../application/listings.dart';
import '../domain/skills.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_editor_sections.dart';
import 'components/listing_trust.dart';
import 'listings_screens.dart' show listingFailureMessage, scopeName;

/// Composes the publication editor for a skill offer or learning request.
class CreateSkillScreen extends ConsumerStatefulWidget {
  const CreateSkillScreen({super.key});

  @override
  ConsumerState<CreateSkillScreen> createState() => _CreateSkillScreenState();
}

class _CreateSkillScreenState extends ConsumerState<CreateSkillScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  SkillDirection _direction = SkillDirection.teach;
  Visibility _scope = Visibility.city;
  Audience _audience = Audience.students;
  String? _categoryId;
  bool _busy = false;
  String? _error;
  Map<String, String> _fieldErrors = {};

  final _trust = ListingTrustDraft();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _trust.dispose();
    super.dispose();
  }

  Future<void> _publish(SkillInput body) async {
    if (_busy) return;
    final l = context.l10n;
    final viewer = ref.read(myProfileProvider).value;
    if (!listingEditorScopes(viewer).contains(body.visibility)) {
      setState(() => _error = l.itemEditorUnavailableScope);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
      _fieldErrors = {};
    });
    try {
      await ref.read(listingPublisherProvider).publishSkill(body);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(SnackBar(content: Text(l.skillPublished)));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = listingFailureMessage(l, error);
        _fieldErrors = listingEditorFieldErrors(l, error);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final employee = user?.accountType == UserOutputAccountType.employee;
    final audience = employee ? Audience.community : _audience;
    final scopes = listingEditorScopes(user);
    final scope = scopes.contains(_scope) ? _scope : Visibility.city;
    final categories = ref.watch(listingCategoriesProvider);
    final items =
        categories.whenOrNull(data: (items) => items) ??
        const <CategoryOutput>[];
    final canSubmit = !_busy && user != null && items.isNotEmpty;

    SkillInput? validatedInput() {
      FocusScope.of(context).unfocus();
      if (!validateListingEditor(_form)) return null;
      final categoryId = _categoryId;
      if (!items.any((item) => item.id == categoryId)) return null;
      return SkillInput(
        trustMinCompleted: _trust.minimumForCreation,
        trustNoUncontestedNoShows: _trust.noShowsForCreation,
        title: _title.text.trim(),
        description: _description.text.trim(),
        direction: _direction,
        visibility: scope,
        audience: audience,
        categoryId: categoryId!,
      );
    }

    return ListingEditorFrame(
      form: _form,
      title: l.skillCreateTitle,
      busy: _busy,
      sections: [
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
                        _fieldErrors.remove('direction');
                      }),
                    ),
                ],
              ),
              if (_fieldErrors['direction'] case final error?)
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
          fieldErrors: _fieldErrors,
          onEdit: (field) {
            if (_fieldErrors.containsKey(field)) {
              setState(() => _fieldErrors.remove(field));
            }
          },
          category: listingEditorCategory(
            l,
            editor: 'skill',
            categories: categories,
            selected: _categoryId,
            error: _fieldErrors['category_id'],
            onChanged: (value) => setState(() {
              _categoryId = value;
              _fieldErrors.remove('category_id');
            }),
            onRetry: () => ref.invalidate(listingCategoriesProvider),
          ),
        ),
        ListingVisibilitySection(
          editor: 'skill',
          scope: scope,
          scopes: scopes,
          audience: audience,
          fieldErrors: _fieldErrors,
          onScopeChanged: (value) => setState(() {
            _scope = value ?? _scope;
            _fieldErrors.remove('visibility');
          }),
          onAudienceChanged: employee
              ? null
              : (value) => setState(() {
                  _audience = value ?? _audience;
                  _fieldErrors.remove('audience');
                }),
        ),
        ListingTrustFields(draft: _trust),
      ],
      actions: ListingEditorActions(
        publishKey: const Key('skill-publish'),
        publishLabel: _error == null ? l.listingPublish : l.errorRetry,
        busy: _busy,
        error: _error == null
            ? null
            : InlineNotice(
                key: const Key('skill-error'),
                message: _error!,
                tone: NoticeTone.error,
              ),
        onPublish: canSubmit
            ? () async {
                if (validatedInput() case final body?) await _publish(body);
              }
            : null,
        onPreview: canSubmit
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
                            .firstWhere((item) => item.id == body.categoryId)
                            .name,
                      ),
                      (l.listingScope, scopeName(l, body.visibility)),
                      (
                        l.listingAudience,
                        listingEditorAudience(l, body.audience),
                      ),
                      (l.listingEditorTerms, l.listingEditorFree),
                    ],
                  );
                }
              }
            : null,
      ),
    );
  }
}
