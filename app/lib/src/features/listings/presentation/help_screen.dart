import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/city_date_time_picker.dart';
import '../../profile/application/my_profile.dart';
import '../application/help_config.dart';
import '../application/listings.dart';
import '../domain/help.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_editor_sections.dart';
import 'components/listing_trust.dart';
import 'listings_screens.dart' show scopeName;

/// Composes the publication editor for a help request.
class CreateHelpScreen extends ConsumerStatefulWidget {
  const CreateHelpScreen({super.key});

  @override
  ConsumerState<CreateHelpScreen> createState() => _CreateHelpScreenState();
}

class _CreateHelpScreenState extends ConsumerState<CreateHelpScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  Visibility _scope = Visibility.city;
  Audience _audience = Audience.students;
  String? _categoryId;
  late DateTime _deadline = clock.now().add(const Duration(days: 1));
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

  Future<void> _publish(HelpRequestInput body) async {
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
      await ref.read(listingPublisherProvider).publishHelpRequest(body);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(SnackBar(content: Text(l.helpPublished)));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = helpFailureMessage(l, error);
        _fieldErrors = listingEditorFieldErrors(l, error);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final config = ref.watch(helpConfigProvider);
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
    final timezone = user?.cityTimezone ?? 'UTC';
    final today = tz.TZDateTime.from(clock.now(), cityLocation(timezone));
    final firstDate = DateTime(today.year, today.month, today.day);

    HelpRequestInput? validatedInput() {
      FocusScope.of(context).unfocus();
      if (!validateListingEditor(_form)) return null;
      if (!items.any((item) => item.id == _categoryId)) return null;
      return HelpRequestInput(
        trustMinCompleted: _trust.minimumForCreation,
        trustNoUncontestedNoShows: _trust.noShowsForCreation,
        title: _title.text.trim(),
        description: _description.text.trim(),
        visibility: scope,
        audience: audience,
        categoryId: _categoryId,
        actualUntil: _deadline,
      );
    }

    return ListingEditorFrame(
      form: _form,
      title: l.helpCreateTitle,
      busy: _busy,
      sections: [
        ListingDetailsSection(
          editor: 'help',
          title: _title,
          description: _description,
          titleLabel: l.listingTitle,
          descriptionLabel: l.helpEditorTask,
          fieldErrors: _fieldErrors,
          onEdit: (field) {
            if (_fieldErrors.containsKey(field)) {
              setState(() => _fieldErrors.remove(field));
            }
          },
          category: listingEditorCategory(
            l,
            editor: 'help',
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
        FormSection(
          title: l.helpDeadline,
          description: l.helpDeadlineHint(config.listingLifetimeDays),
          child: FormField<DateTime>(
            initialValue: _deadline,
            validator: (value) {
              final issue = helpDeadlineIssue(
                value!,
                lifetime: config.listingLifetime,
              );
              return issue == null
                  ? null
                  : helpDeadlineError(
                      l,
                      issue,
                      lifetimeDays: config.listingLifetimeDays,
                    );
            },
            builder: (field) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CityDateTimePicker(
                  key: const Key('help-deadline'),
                  value: _deadline,
                  timezone: timezone,
                  city: timezone,
                  firstDate: firstDate,
                  lastDate: firstDate.add(config.listingLifetime),
                  onChanged: (value) {
                    field.didChange(value);
                    setState(() {
                      _deadline = value;
                      _fieldErrors.remove('actual_until');
                    });
                    if (field.hasError) field.validate();
                  },
                ),
                if (field.errorText ?? _fieldErrors['actual_until']
                    case final error?)
                  InlineNotice(
                    key: const Key('help-deadline-error'),
                    message: error,
                    tone: NoticeTone.error,
                  ),
              ],
            ),
          ),
        ),
        ListingVisibilitySection(
          editor: 'help',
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
        publishKey: const Key('help-publish'),
        publishLabel: _error == null ? l.listingPublish : l.errorRetry,
        busy: _busy,
        error: _error == null
            ? null
            : InlineNotice(
                key: const Key('help-error'),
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
                        l.listingCategory,
                        items
                            .firstWhere((item) => item.id == body.categoryId)
                            .name,
                      ),
                      (
                        l.helpDeadline,
                        formatCityTime(
                          body.actualUntil,
                          timezone: timezone,
                          city: timezone,
                          l10n: l,
                          includeDate: true,
                        ),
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
