import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../application/listing_editor_mutation.dart';
import '../application/listings.dart';
import '../domain/feed.dart';
import '../domain/publication.dart';
import 'components/listing_editor.dart';
import 'components/local_listing_draft.dart';
import 'components/service_listing_layout.dart';
import 'listings_screens.dart';

/// A headman publishes a pinned notice for their dormitory or faculty
/// (ТЗ п. 5.1.5); the server checks the scope and the pin deadline.
class CreatePublicationScreen extends ConsumerStatefulWidget {
  const CreatePublicationScreen({this.initial, super.key});

  /// The notice to edit; `null` when creating a new one.
  final ListingOutput? initial;

  @override
  ConsumerState<CreatePublicationScreen> createState() =>
      _CreatePublicationScreenState();
}

class _CreatePublicationScreenState
    extends ConsumerState<CreatePublicationScreen>
    with LocalListingDraft<CreatePublicationScreen> {
  late final _mutation = ListingEditorMutation(
    () => draftIdentity,
    checkpointDraft,
  );
  @override
  String get draftKind => 'publication';

  @override
  String? get draftListingId => widget.initial?.id;

  int? _draftVersion;

  @override
  Map<String, Object?> snapshotDraft() {
    final available = publicationScopes(ref.read(myProfileProvider).value);
    final selected = scope ?? (available.length == 1 ? available.single : null);
    return {
      'title': title.text,
      'description': description.text,
      'pin': pinnedUntil.toUtc().toIso8601String(),
      'visibility': selected?.visibility.toJson(),
      'dormitoryId': selected?.dormitoryId,
      'facultyId': selected?.facultyId,
      'version': _draftVersion ?? _current?.version,
    };
  }

  @override
  void restoreDraft(Map<String, Object?> draft) {
    title.text = draft.text('title');
    description.text = draft.text('description');
    pinnedUntil = draft.date('pin') ?? pinnedUntil;
    _draftVersion = draft['version'] as int?;
    if (_current == null && draft.visibility != null) {
      scope = PublicationScope(
        visibility: draft.visibility!,
        dormitoryId: draft['dormitoryId'] as String?,
        facultyId: draft['facultyId'] as String?,
      );
    }
  }

  ListingOutput? _current;
  final title = TextEditingController();
  final description = TextEditingController();

  late DateTime pinnedUntil;
  PublicationScope? scope;

  @override
  void initState() {
    super.initState();
    final item = _current = widget.initial;
    title.text = item?.title ?? '';
    description.text = item?.description ?? '';
    pinnedUntil = item?.pinnedUntil ?? clock.now().add(const Duration(days: 7));
    if (item != null) {
      scope = PublicationScope(
        visibility: item.visibility,
        dormitoryId: item.dormitoryId,
        facultyId: item.facultyId,
      );
    }
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> save(PublicationScope selected) async {
    final api = ref.read(campusApiProvider).listings;
    final item = _current;
    if (item != null) {
      final body = ListingEdit(
        title: title.text.trim(),
        description: description.text.trim(),
        version: _draftVersion ?? item.version,
        pinnedUntil: pinnedUntil,
      );
      await _mutation.save(
        body,
        (options) =>
            api.editListing(listingId: item.id, body: body, options: options),
      );
    } else {
      final user = ref.read(myProfileProvider).value;
      if (!publicationScopes(user).contains(selected)) return;
      final body = PublicationInput(
        title: title.text.trim(),
        description: description.text.trim(),
        visibility: selected.visibility,
        dormitoryId: selected.dormitoryId,
        facultyId: selected.facultyId,
        pinnedUntil: pinnedUntil,
      );
      await _mutation.save(
        body,
        (options) => api.publishPublication(body: body, options: options),
      );
    }
    if (!mounted) return;
    await discardPublishedDraft();
    if (!mounted) return;
    refreshListings(ref);
    Navigator.of(context).pop();
  }

  bool _editable(ListingOutput item) =>
      item.status == ListingStatus.active ||
      item.status == ListingStatus.busy ||
      item.status == ListingStatus.draft;

  Future<bool> _reviewVersion() async {
    final api = ref.read(campusApiProvider).listings;
    final latest = await api.getListing(listingId: _current!.id);
    if (!mounted) return false;
    final l = context.l10n;
    final pin = latest.pinnedUntil;
    final editable = _editable(latest);
    final accepted = await showEditorSnapshot(
      context,
      title: l.listingEditorCurrentVersion,
      confirmLabel: editable ? l.listingEditorKeepDraft : null,
      children: [
        Text(listingName(l, latest.status)),
        if (editable) Text(l.listingEditorReviewHint),
        Text(latest.title, style: Theme.of(context).textTheme.titleLarge),
        Text(latest.description),
        EditorSnapshotValue(
          l.feedPinUntil,
          pin == null
              ? l.publicationEditorUnpinned
              : editorCityTime(l, pin, latest.cityTimezone),
        ),
      ],
    );
    if (!mounted) return false;
    if (accepted || !editable) {
      setState(() {
        _current = latest;
        _draftVersion = null;
      });
    }
    return accepted || !editable;
  }

  String _saveFailure(AppLocalizations l, Object error) {
    final failure = ApiFailure.from(error);
    return widget.initial == null &&
            failure is ProblemFailure &&
            (failure.code == ProblemCode.forbidden ||
                failure.code == ProblemCode.listingForbidden)
        ? l.publicationEditorPermissionChanged
        : listingFailureMessage(l, error);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final scopes = publicationScopes(user);
    final item = _current;
    final editing = item != null;
    final selected = editing || scopes.contains(scope)
        ? scope
        : scope == null && scopes.length == 1
        ? scopes.single
        : null;
    final chooseScope =
        !editing &&
        (scopes.length > 1 || (scopes.isNotEmpty && selected == null));
    final allowed = (item == null || _editable(item)) && user != null;
    final cityId = user?.cityId;
    final dormitories = cityId == null
        ? const <CityPlaceOut>[]
        : ref.watch(dormitoriesProvider(cityId)).value ??
              const <CityPlaceOut>[];
    final faculties = cityId == null
        ? const <CityPlaceOut>[]
        : ref.watch(facultiesProvider(cityId)).value ?? const <CityPlaceOut>[];
    String placeName(PublicationScope value) {
      if (value.visibility == Visibility.dormitory) {
        for (final place in dormitories) {
          if (place.id == value.dormitoryId) return place.name;
        }
        return l.profileDormitory;
      }
      for (final place in faculties) {
        if (place.id == value.facultyId) return place.name;
      }
      return l.profileFaculty;
    }

    final timezone =
        item?.cityTimezone ?? user?.cityTimezone ?? draftTimezone ?? 'UTC';
    final today = tz.TZDateTime.from(clock.now(), cityLocation(timezone));
    final firstDate = DateTime(today.year, today.month, today.day);
    final lastDate = firstDate.add(const Duration(days: 365));
    observeDraft();
    return ListingEditorFrame(
      key: draftFormKey,
      onDraftChanged: observeDraft,
      loadingDraft: !draftLoaded,
      saveDraft: saveLocalDraft,
      title: editing ? l.feedEditPublication : l.feedCreatePublication,
      submitLabel: editing ? l.listingSaveChanges : l.listingPublish,
      submitKey: const Key('publication-submit'),
      enabled: allowed && (selected != null || chooseScope),
      save: () => save(selected!),
      failureMessage: _saveFailure,
      isVersionConflict: isListingVersionConflict,
      reviewVersion: editing ? _reviewVersion : null,
      preview: () => [
        Text(title.text.trim(), style: Theme.of(context).textTheme.titleLarge),
        Text(description.text.trim()),
        EditorSnapshotValue(l.feedPublicationScope, placeName(selected!)),
        EditorSnapshotValue(
          l.feedPinUntil,
          editorCityTime(l, pinnedUntil, timezone),
        ),
      ],
      sections: [
        if (item != null && !_editable(item))
          InlineNotice(
            message: l.listingTransitionConflict,
            tone: NoticeTone.warning,
          ),
        FormSection(
          key: ValueKey(('publication-scope-section', selected, scopes.length)),
          title: l.publicationEditorScope,
          description: editing
              ? l.publicationEditorFixedScope
              : l.publicationEditorRole,
          child: chooseScope
              ? DropdownButtonFormField<PublicationScope>(
                  key: const Key('publication-scope'),
                  initialValue: selected,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l.feedPublicationScope,
                  ),
                  items: [
                    for (final value in scopes)
                      DropdownMenuItem(
                        value: value,
                        child: Text(placeName(value)),
                      ),
                  ],
                  validator: (_) => selected == null ? l.profileChoose : null,
                  onChanged: (value) => setState(() => scope = value),
                )
              : selected == null
              ? InlineNotice(message: l.feedNoScope, tone: NoticeTone.warning)
              : EditorSnapshotValue(
                  l.feedPublicationScope,
                  placeName(selected),
                ),
        ),
        FormSection(
          title: l.collectiveEditorDetails,
          child: EditorFieldGroup(
            children: [
              TextFormField(
                key: const Key('publication-title'),
                controller: title,
                decoration: InputDecoration(labelText: l.listingTitle),
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.listingEditorRequired
                    : null,
              ),
              TextFormField(
                key: const Key('publication-description'),
                controller: description,
                decoration: InputDecoration(labelText: l.listingDescription),
                minLines: 3,
                maxLines: null,
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.listingEditorRequired
                    : null,
              ),
            ],
          ),
        ),
        FormSection(
          title: l.publicationEditorPin,
          child: EditorDateTimeField(
            label: l.feedPinUntil,
            value: pinnedUntil,
            timezone: timezone,
            firstDate: firstDate,
            lastDate: lastDate,
            validator: () =>
                pinnedUntil.isAfter(clock.now()) ? null : l.feedPinInFuture,
            onChanged: (value) => setState(() => pinnedUntil = value),
          ),
        ),
      ],
    );
  }
}

/// The publication audience and the currently effective pin.
class PublicationDetails extends ConsumerWidget {
  const PublicationDetails({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final areaId = switch (item.visibility) {
      VisibilityKnown(value: VisibilityValue.dormitory) => item.dormitoryId,
      VisibilityKnown(value: VisibilityValue.faculty) => item.facultyId,
      _ => null,
    };
    final places = areaId == null
        ? null
        : ref
              .watch(
                item.visibility == Visibility.dormitory
                    ? dormitoriesProvider(item.cityId)
                    : facultiesProvider(item.cityId),
              )
              .value;
    final area = places?.where((place) => place.id == areaId).firstOrNull;
    final scope = area?.name ?? scopeName(l, item.visibility);
    final pin = item.pinnedUntil;
    return ListingDetailCard(
      key: const Key('publication-details'),
      children: [
        Column(
          spacing: CampusSpace.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScopeBadge(label: scope),
            if (pin != null && isPinnedAt(item, clock.now()))
              InlineNotice(
                title: l.feedPinned,
                leadingIcon: Icons.push_pin_outlined,
                liveRegion: false,
                message: l.feedPinnedUntil(
                  editorCityTime(l, pin, item.cityTimezone),
                ),
              )
            else
              ScopeBadge(
                label: l.publicationEditorUnpinned,
                icon: Icons.push_pin_outlined,
              ),
          ],
        ),
      ],
    );
  }
}

/// Edit and unpin controls of a notice; shown to its author.
class PublicationActions extends ConsumerWidget {
  const PublicationActions({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return Wrap(
      spacing: CampusSpace.sm,
      runSpacing: CampusSpace.sm,
      children: [
        TextButton.icon(
          key: const Key('publication-edit'),
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => CreatePublicationScreen(initial: item),
            ),
          ),
          icon: const Icon(Icons.edit_outlined),
          label: Text(l.feedEditPublication),
        ),
        if (item.pinnedUntil != null)
          ListingAction(
            label: l.feedUnpin,
            run: () async {
              await ref
                  .read(campusApiProvider)
                  .listings
                  .unpinPublication(listingId: item.id);
            },
          ),
      ],
    );
  }
}
