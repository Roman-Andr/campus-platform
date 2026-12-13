import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show CancelToken, DioException, Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/city_date_time_picker.dart';
import '../../points/domain/points.dart';
import '../../profile/application/my_profile.dart';
import '../application/assistant_listing_seed.dart';
import '../application/help_config.dart';
import '../application/listings.dart';
import '../application/service_listing_draft.dart';
import '../domain/help.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_editor_sections.dart';
import 'components/listing_trust.dart';
import 'components/service_editor_draft.dart';
import 'components/service_points_fields.dart';
import 'listing_photos.dart' show ListingGallery;
import 'listings_screens.dart' show scopeName;

/// Composes the publication editor for a help request.
class CreateHelpScreen extends StatelessWidget {
  const CreateHelpScreen({
    this.initial,
    this.assistantDraftId,
    this.assistantPreview,
    super.key,
  }) : _photoSession = null;

  const CreateHelpScreen.forPhotoDraft(
    ListingOutput draft,
    CancelToken session, {
    super.key,
  }) : initial = draft,
       _photoSession = session,
       assistantDraftId = null,
       assistantPreview = null;

  final ListingOutput? initial;
  final String? assistantDraftId;
  final AssistantListingPreview? assistantPreview;
  final CancelToken? _photoSession;

  @override
  Widget build(BuildContext context) => _photoSession != null
      ? _HelpEditor(initial: initial, photoSession: _photoSession)
      : ServiceEditorEntry(
          entry:
              AssistantListingSeed.entryFor('help', assistantDraftId) ??
              ['help', ?initial?.id].join('/'),
          builder: (draft) => _HelpEditor(
            initial: initial,
            draft: draft,
            assistantPreview: assistantPreview,
          ),
        );
}

/// Manage a private server-side Help draft without an assistant conversation.
class HelpDraftOwnerActions extends ConsumerStatefulWidget {
  const HelpDraftOwnerActions({required this.listing, super.key});

  final ListingOutput listing;

  @override
  ConsumerState<HelpDraftOwnerActions> createState() =>
      _HelpDraftOwnerActionsState();
}

class _HelpDraftOwnerActionsState extends ConsumerState<HelpDraftOwnerActions> {
  final _session = CancelToken();
  late final _owner = ref.read(authStorageProvider).current?.sessionIdentity;
  bool _busy = false;
  bool _failed = false;

  bool _ownsSession() =>
      mounted &&
      !_session.isCancelled &&
      _owner != null &&
      identical(_owner, ref.read(authStorageProvider).current?.sessionIdentity);

  @override
  void dispose() {
    _session.cancel();
    super.dispose();
  }

  Future<void> _act({required bool discard}) async {
    if (_busy || !_ownsSession()) return;
    final l = context.l10n;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final listing = widget.listing;
    bool active() => _ownsSession() && route?.isCurrent == true;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final api = ref.read(campusApiProvider);
      if (discard) {
        final approved = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l.helpDraftDiscardTitle),
            content: Text(l.helpDraftDiscardBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l.listingCancelKeep),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l.helpDraftDiscard),
              ),
            ],
          ),
        );
        if (approved != true || !active()) return;
        await api.listings.discardPrivateHelpDraft(
          listingId: listing.id,
          cancelToken: _session,
        );
        if (active()) {
          refreshListings(ref);
          ref.invalidate(listingProvider(listing.id));
        }
        return;
      }
      final viewer = await api.profile.getMe(cancelToken: _session);
      if (!active()) return;
      final current = await api.listings.getListing(
        listingId: listing.id,
        cancelToken: _session,
      );
      if (!active()) return;
      if (current.id != listing.id ||
          current.authorId != viewer.id ||
          current.kind != 'help' ||
          current.status != ListingStatus.draft ||
          current.previewUrl == null) {
        setState(() => _failed = true);
        return;
      }
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            allowSnapshotting: false,
            builder: (_) => FutureBuilder<DioException>(
              future: _session.whenCancel,
              builder: (context, _) => _ownsSession()
                  ? CreateHelpScreen.forPhotoDraft(current, _session)
                  : Scaffold(appBar: AppBar(leading: const BackButton())),
            ),
          ),
        ),
      );
    } on Object {
      if (active()) setState(() => _failed = true);
    } finally {
      if (_ownsSession()) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final active = _ownsSession();
    ref.listen(authStatusProvider, (_, _) {
      if (!_ownsSession() && !_session.isCancelled) _session.cancel();
    });
    final available = active && !_busy && ref.watch(networkStatusProvider);
    return Wrap(
      spacing: 8,
      children: [
        TextButton(
          onPressed: available ? () => _act(discard: false) : null,
          child: Text(l.listingEditDraft),
        ),
        TextButton(
          onPressed: available ? () => _act(discard: true) : null,
          child: Text(l.helpDraftDiscard),
        ),
        if (_failed) Text(l.assistantPhotoDraftUnavailable),
      ],
    );
  }
}

class _HelpEditor extends ConsumerStatefulWidget {
  const _HelpEditor({
    this.initial,
    this.draft,
    this.assistantPreview,
    this.photoSession,
  });

  final ListingOutput? initial;
  final ServiceListingDraft? draft;
  final AssistantListingPreview? assistantPreview;
  final CancelToken? photoSession;

  @override
  ConsumerState<_HelpEditor> createState() => _HelpEditorState();
}

class _HelpEditorState extends ConsumerState<_HelpEditor>
    with ServiceEditorDraftActions<_HelpEditor> {
  final _form = GlobalKey<FormState>();
  final _photoPublishKeys = MutationKeys();
  bool get _editing => widget.initial != null && widget.photoSession == null;
  @override
  late final localDraft = widget.draft;
  late final Map<String, Object?> _restored = switch (localDraft?.restored) {
    final data? when data.isNotEmpty => data,
    _ => AssistantListingSeed.form(widget.assistantPreview),
  };
  late final _title = TextEditingController(
    text: _restored['title'] as String? ?? widget.initial?.title ?? '',
  );
  late final _description = TextEditingController(
    text:
        _restored['description'] as String? ??
        widget.initial?.description ??
        '',
  );
  late final _location = TextEditingController(
    text:
        _restored['location'] as String? ?? widget.initial?.helpLocation ?? '',
  );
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
  late DateTime _deadline = switch (_restored['deadline']) {
    final String value => DateTime.parse(value),
    _ => widget.initial?.expiresAt ?? clock.now().add(const Duration(days: 1)),
  };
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
    _location.dispose();
    _trust.dispose();
    _pointsDuration.dispose();
    super.dispose();
  }

  @override
  Map<String, Object?> draftForm() => {
    'version': _restored['version'] ?? widget.initial?.version,
    'title': _title.text,
    'description': _description.text,
    'location': _location.text,
    'scope': _scope.toJson(),
    'audience': _audience.toJson(),
    'categoryId': _categoryId,
    'deadline': _deadline.toUtc().toIso8601String(),
    'paid': _paid,
    'pointsDuration': _pointsDuration.text,
    'trustMinimum': _trust.minimum.text,
    'trustNoShows': _trust.noUncontestedNoShows,
  };

  Future<void> _publish(HelpRequestInput body) async {
    if (busy || !ref.read(networkStatusProvider)) return;
    final l = context.l10n;
    final initial = widget.initial;
    final viewer = ref.read(myProfileProvider).value;
    final session = widget.photoSession;
    if (session != null &&
        (session.isCancelled ||
            initial?.status != ListingStatus.draft ||
            initial?.kind != 'help' ||
            viewer == null ||
            viewer.id != initial?.authorId)) {
      return;
    }
    if (!_editing &&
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
      if (session != null && initial != null && viewer != null) {
        final publication = HelpDraftPublicationInput(
          title: body.title,
          description: body.description,
          version: initial.version,
          visibility: body.visibility,
          audience: body.audience,
          categoryId: body.categoryId,
          actualUntil: body.actualUntil,
          helpLocation: body.helpLocation,
          pointsDurationMinutes: body.pointsDurationMinutes,
          trustMinCompleted: body.trustMinCompleted,
          trustNoUncontestedNoShows: body.trustNoUncontestedNoShows,
          expectedAreaId: switch (body.visibility) {
            Visibility.city => viewer.cityId,
            Visibility.faculty => viewer.facultyId,
            Visibility.dormitory => viewer.dormitoryId,
            _ => null,
          },
        );
        final intent = jsonEncode(publication.toJson());
        await publisher.publishHelpDraft(
          initial.id,
          publication,
          options: Options(
            headers: {idempotencyKeyHeader: _photoPublishKeys.of(intent)},
          ),
          cancelToken: session,
        );
        _photoPublishKeys.done(intent);
      } else if (initial != null) {
        await publisher.edit(
          initial.id,
          ListingEdit(
            title: body.title,
            description: body.description,
            version: _restored['version'] as int? ?? initial.version,
            pointsDurationMinutes: body.pointsDurationMinutes ?? 0,
            categoryId: body.categoryId,
            helpLocation: body.helpLocation ?? '',
            trustMinCompleted: _trust.minimumChange(initial),
            trustNoUncontestedNoShows: _trust.noShowsChange(initial),
          ),
        );
        await localDraft?.discard();
      } else if (localDraft case final draft?) {
        await draft.publish(
          form: draftForm(),
          body: body.toJson(),
          send: (json, options) => publisher.publishHelpRequest(
            HelpRequestInput.fromJson(json),
            options: options,
          ),
        );
      } else {
        await publisher.publishHelpRequest(body);
      }
      if (!mounted || session?.isCancelled == true) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(_editing ? l.serviceListingSaved : l.helpPublished),
        ),
      );
    } on Object catch (error) {
      if (!mounted || session?.isCancelled == true) return;
      setState(() {
        errorMessage = error is ServiceDraftWriteFailure
            ? l.itemDraftWriteFailed
            : helpFailureMessage(l, error);
        fieldErrors = listingEditorFieldErrors(l, error);
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final editing = _editing;
    final online = ref.watch(networkStatusProvider);
    final pending = localDraft?.pendingBody;
    final config = ref.watch(helpConfigProvider);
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
        (editing || items.isNotEmpty || pending != null);
    final timezone = user?.cityTimezone ?? 'UTC';
    final today = tz.TZDateTime.from(clock.now(), cityLocation(timezone));
    final firstDate = DateTime(today.year, today.month, today.day);

    HelpRequestInput? validatedInput() {
      FocusScope.of(context).unfocus();
      if (!validateListingEditor(_form)) return null;
      if (!editing && !items.any((item) => item.id == _categoryId)) return null;
      final location = _location.text.trim();
      return HelpRequestInput(
        pointsDurationMinutes: _paid
            ? parsePointsDuration(_pointsDuration.text)
            : null,
        trustMinCompleted: _trust.minimumForCreation,
        trustNoUncontestedNoShows: _trust.noShowsForCreation,
        title: _title.text.trim(),
        description: _description.text.trim(),
        visibility: _scope,
        audience: audience,
        categoryId: _categoryId,
        actualUntil: _deadline,
        helpLocation: location.isEmpty ? null : location,
      );
    }

    observeServiceDraft();
    return ListingEditorFrame(
      onDraftChanged: observeServiceDraft,
      form: _form,
      title: editing ? l.itemEditorEdit : l.helpCreateTitle,
      busy: busy || pending != null,
      sections: [
        if (widget.initial case final draft? when widget.photoSession != null)
          ListingGallery(id: draft.id),
        ListingDetailsSection(
          editor: 'help',
          title: _title,
          description: _description,
          titleLabel: l.listingTitle,
          descriptionLabel: l.helpEditorTask,
          fieldErrors: fieldErrors,
          onEdit: (field) {
            if (fieldErrors.containsKey(field)) {
              setState(() => fieldErrors.remove(field));
            }
          },
          category: listingEditorCategory(
            l,
            editor: 'help',
            optional: editing && widget.initial?.categoryId == null,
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
          title: l.helpLocation,
          child: TextFormField(
            key: const Key('help-location'),
            controller: _location,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: l.helpEditorLocation,
              errorText: fieldErrors['help_location'],
            ),
            onChanged: (_) {
              if (fieldErrors.containsKey('help_location')) {
                setState(() => fieldErrors.remove('help_location'));
              }
            },
          ),
        ),
        if (!editing)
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
                        fieldErrors.remove('actual_until');
                      });
                      if (field.hasError) field.validate();
                    },
                  ),
                  if (field.errorText ?? fieldErrors['actual_until']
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
        if (!editing)
          ListingVisibilitySection(
            editor: 'help',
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
            publishKey: const Key('help-publish'),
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
                    key: const Key('help-error'),
                    message: errorMessage!,
                    tone: NoticeTone.error,
                  ),
            onPublish: canSubmit
                ? () async {
                    final body = pending == null
                        ? validatedInput()
                        : HelpRequestInput.fromJson(pending);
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
                          if (items
                                  .where((item) => item.id == body.categoryId)
                                  .firstOrNull
                              case final category?)
                            (l.listingCategory, category.name),
                          if (body.helpLocation case final location?)
                            (l.helpLocation, location),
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
