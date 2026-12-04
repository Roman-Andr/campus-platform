import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../chat/application/chats.dart';
import '../../communities/community_screens.dart';
import '../../profile/application/my_profile.dart';
import '../application/events.dart';
import '../application/listing_editor_mutation.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';
import '../data/item_draft_store.dart';
import '../domain/event.dart';
import 'cancellation.dart';
import 'components/listing_editor.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_trust.dart';
import 'components/local_listing_draft.dart';
import 'components/service_listing_layout.dart';
import 'listing_photos.dart';
import 'listings_screens.dart';
import 'waitlist_widgets.dart';

/// Explains the event-specific conflicts of the server (Problem Details).
String eventFailureMessage(AppLocalizations l, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.eventCapacityConflict),
      ) =>
        l.eventCapacityConflict,
      ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.eventTimeInvalid),
      ) =>
        l.eventTimeInvalid,
      _ => listingFailureMessage(l, error),
    };

/// Creates an event, or edits its schedule, place and seat limit.
///
/// Title, description and scope are set once at creation: the server changes
/// only the schedule, location and capacity afterwards, so the form keeps the
/// remaining fields read-only.
class CreateEventScreen extends ConsumerStatefulWidget {
  const CreateEventScreen({
    this.initial,
    this.ride = false,
    this.clubPageId,
    super.key,
  });

  final bool ride;
  final String? clubPageId;

  /// The event to edit; `null` when creating a new one.
  final ListingOutput? initial;

  @override
  ConsumerState<CreateEventScreen> createState() => _CreateEventScreenState();
}

class EventCreateRoute extends StatelessWidget {
  const EventCreateRoute({this.ride = false, this.clubPageId, super.key});

  final bool ride;
  final String? clubPageId;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [listingPhotoDraftProvider.overrideWith(ListingPhotoDraft.new)],
    child: CreateEventScreen(ride: ride, clubPageId: clubPageId),
  );
}

class _CreateEventScreenState extends ConsumerState<CreateEventScreen>
    with LocalListingDraft<CreateEventScreen> {
  late final _mutation = ListingEditorMutation(
    () => draftIdentity,
    checkpointDraft,
  );
  @override
  String get draftKind => _ride ? rideKind : 'event';

  bool get _ride => widget.ride || widget.initial?.kind == rideKind;

  @override
  String? get draftListingId => widget.initial?.id;

  final _draftScope = ListingDraftScope();
  int? _draftVersion;
  bool _pickingPhotos = false;
  late String? _clubPageId = widget.clubPageId;

  @override
  Map<String, Object?> snapshotDraft() => {
    'title': title.text,
    'description': description.text,
    'location': location.text,
    if (_ride) 'destination': destination.text,
    'capacity': capacity.text,
    'startsAt': startsAt.toUtc().toIso8601String(),
    'endsAt': endsAt.toUtc().toIso8601String(),
    'visibility': scope.toJson(),
    'area': _draftScope.snapshot(ref.read(myProfileProvider).value, scope),
    'audience': audience.toJson(),
    'categoryId': categoryId,
    'clubPageId': _clubPageId,
    'trustMinimum': _trust.minimum.text,
    'trustNoShows': _trust.noUncontestedNoShows,
    'version': _draftVersion ?? _current?.version,
    'photoUploads': [
      for (final slot in _draftPhotoSlots)
        if (slot.phase == PhotoSlotPhase.ready)
          {
            'fileId': slot.fileId,
            'expiresAt': slot.expiresAt?.toIso8601String(),
          }
        else
          null,
    ],
  };

  @override
  void restoreDraft(Map<String, Object?> draft) {
    if (!editing) {
      title.text = draft.text('title');
      description.text = draft.text('description');
      scope = draft.visibility ?? scope;
      _draftScope.restore(draft['area'] as String?);
      audience = draft.audience ?? audience;
      categoryId = draft['categoryId'] as String?;
      _clubPageId = widget.clubPageId ?? draft['clubPageId'] as String?;
    }
    location.text = draft.text('location');
    destination.text = draft.text('destination');
    capacity.text = draft.text('capacity');
    startsAt = draft.date('startsAt') ?? startsAt;
    endsAt = draft.date('endsAt') ?? endsAt;
    _trust.minimum.text = draft.text('trustMinimum');
    _trust.noUncontestedNoShows = draft['trustNoShows'] == true;
    _draftVersion = draft['version'] as int?;
  }

  Iterable<PhotoSlot> get _draftPhotoSlots => editing
      ? const []
      : ref.read(listingPhotoDraftProvider).where((slot) => slot.bytes != null);

  @override
  List<ItemDraftPhoto> snapshotDraftPhotos() => [
    for (final slot in _draftPhotoSlots) (name: slot.name, bytes: slot.bytes!),
  ];

  @override
  void restoreDraftPhotos(ItemDraft draft) {
    if (editing) return;
    final uploads = draft.form['photoUploads'] as List<Object?>? ?? const [];
    ref
        .read(listingPhotoDraftProvider.notifier)
        .restoreLocal(
          draft.photos,
          uploads: [
            for (final upload in uploads)
              if (upload case {
                'fileId': final String id,
                'expiresAt': final String expiresAt,
              })
                (id: id, expiresAt: DateTime.parse(expiresAt))
              else
                null,
          ],
        );
  }

  ListingOutput? _current;
  final title = TextEditingController();
  final description = TextEditingController();
  final location = TextEditingController();
  final destination = TextEditingController();
  final capacity = TextEditingController();

  late DateTime startsAt;
  late DateTime endsAt;
  Visibility scope = Visibility.city;
  Audience audience = Audience.students;
  String? categoryId;

  bool get editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final item = _current = widget.initial;
    final now = clock.now();
    title.text = item?.title ?? '';
    description.text = item?.description ?? '';
    location.text = item?.eventLocation ?? '';
    destination.text = item?.rideDestination ?? '';
    capacity.text = item?.eventCapacity?.toString() ?? '';
    startsAt = item?.eventStartsAt ?? now.add(const Duration(days: 1));
    endsAt = item?.eventEndsAt ?? startsAt.add(const Duration(hours: 2));
    if (item != null) {
      scope = item.visibility;
      audience = item.audience;
      categoryId = item.categoryId;
    }
  }

  late final _trust = ListingTrustDraft(widget.initial);

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    location.dispose();
    destination.dispose();
    capacity.dispose();
    _trust.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final api = ref.read(campusApiProvider).listings;
    final item = _current;
    final seats = int.parse(capacity.text.trim());
    if (item != null && _ride) {
      final body = RideEdit(
        trustMinCompleted: _trust.minimumChange(widget.initial!),
        trustNoUncontestedNoShows: _trust.noShowsChange(widget.initial!),
        version: _draftVersion ?? item.version,
        startsAt: startsAt,
        location: location.text.trim(),
        destination: destination.text.trim(),
        capacity: seats,
      );
      await _mutation.save(
        body,
        (options) =>
            api.editRide(listingId: item.id, body: body, options: options),
      );
    } else if (item != null) {
      final body = EventEdit(
        trustMinCompleted: _trust.minimumChange(widget.initial!),
        trustNoUncontestedNoShows: _trust.noShowsChange(widget.initial!),
        version: _draftVersion ?? item.version,
        startsAt: startsAt,
        endsAt: endsAt,
        location: location.text.trim(),
        capacity: seats,
      );
      await _mutation.save(
        body,
        (options) =>
            api.editEvent(listingId: item.id, body: body, options: options),
      );
    } else {
      final user = ref.read(myProfileProvider).value;
      if (!listingEditorScopes(user).contains(scope) ||
          !_draftScope.matches(user, scope)) {
        return;
      }
      final photos = ref.read(listingPhotoDraftProvider.notifier);
      if (photos.expireUploads()) return;
      await photos.uploadLocal();
      if (!mounted || !photos.allReady) return;
      final employee = user?.accountType == UserOutputAccountType.employee;
      if (_ride) {
        final body = RideInput(
          trustMinCompleted: _trust.minimumForCreation,
          trustNoUncontestedNoShows: _trust.noShowsForCreation,
          title: title.text.trim(),
          description: description.text.trim(),
          visibility: scope,
          audience: employee ? Audience.community : audience,
          categoryId: categoryId,
          clubPageId: _clubPageId,
          startsAt: startsAt,
          destination: destination.text.trim(),
          location: location.text.trim(),
          capacity: seats,
          photoIds: photos.readyIds,
          expectedAreaId: _draftScope.snapshot(user, scope),
        );
        await _mutation.save(
          body,
          (options) => api.publishRide(body: body, options: options),
        );
      } else {
        final body = EventInput(
          trustMinCompleted: _trust.minimumForCreation,
          trustNoUncontestedNoShows: _trust.noShowsForCreation,
          title: title.text.trim(),
          description: description.text.trim(),
          visibility: scope,
          audience: employee ? Audience.community : audience,
          categoryId: categoryId,
          clubPageId: _clubPageId,
          startsAt: startsAt,
          endsAt: endsAt,
          location: location.text.trim(),
          capacity: seats,
          photoIds: photos.readyIds,
          expectedAreaId: _draftScope.snapshot(user, scope),
        );
        await _mutation.save(
          body,
          (options) => api.publishEvent(body: body, options: options),
        );
      }
    }
    if (!mounted) return;
    await discardPublishedDraft();
    if (!mounted) return;
    refreshListings(ref);
    Navigator.of(context).pop();
  }

  List<Widget> _scheduleAndPlace({
    required String timezone,
    required DateTime? start,
    required DateTime? end,
    required String? place,
    required String? destination,
    required String? seats,
  }) {
    final l = context.l10n;
    return [
      if (start != null)
        EditorSnapshotValue(
          _ride ? l.rideDepartureTime : l.eventStartsAt,
          editorCityTime(l, start, timezone),
        ),
      if (!_ride && end != null)
        EditorSnapshotValue(l.eventEndsAt, editorCityTime(l, end, timezone)),
      if (place != null)
        EditorSnapshotValue(
          _ride ? l.rideDeparturePlace : l.eventLocation,
          place,
        ),
      if (_ride && destination != null)
        EditorSnapshotValue(l.rideDestination, destination),
      if (seats != null) EditorSnapshotValue(l.eventCapacity, seats),
    ];
  }

  Future<bool> _reviewVersion() async {
    final api = ref.read(campusApiProvider).listings;
    final latest = await api.getListing(listingId: _current!.id);
    if (!mounted) return false;
    final l = context.l10n;
    final editable = _editable(latest);
    final accepted = await showEditorSnapshot(
      context,
      title: l.listingEditorCurrentVersion,
      confirmLabel: editable ? l.listingEditorKeepDraft : null,
      children: [
        Text(latest.title),
        Text(listingName(l, latest.status)),
        if (editable) Text(l.listingEditorReviewHint),
        ..._scheduleAndPlace(
          timezone: latest.cityTimezone,
          start: latest.eventStartsAt,
          end: latest.eventEndsAt,
          place: latest.eventLocation,
          destination: latest.rideDestination,
          seats: latest.eventCapacity?.toString(),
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

  bool _editable(ListingOutput item) =>
      item.status == ListingStatus.active || item.status == ListingStatus.busy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final online = ref.watch(networkStatusProvider);
    final user = ref.watch(myProfileProvider).value;
    final scopes = listingEditorScopes(user);
    final scopeAvailable =
        scopes.contains(scope) && _draftScope.matches(user, scope);
    final photos = editing
        ? const <PhotoSlot>[]
        : ref.watch(listingPhotoDraftProvider);
    final photosReady =
        !_pickingPhotos &&
        photos.every(
          (slot) =>
              slot.phase == PhotoSlotPhase.ready ||
              slot.phase == PhotoSlotPhase.local,
        );
    final categories = editing
        ? null
        : ref.watch(nonFoodListingCategoriesProvider);
    final item = _current;
    final timezone =
        item?.cityTimezone ?? user?.cityTimezone ?? draftTimezone ?? 'UTC';
    final today = tz.TZDateTime.from(clock.now(), cityLocation(timezone));
    final firstDate = DateTime(today.year, today.month, today.day);
    final lastDate = firstDate.add(const Duration(days: 365));
    final registered = item == null ? null : eventRegisteredCount(item);
    final employee = user?.accountType == UserOutputAccountType.employee;
    final allowed = editing
        ? item != null && _editable(item)
        : canCreateEvent(user);

    observeDraft();
    return ListingEditorFrame(
      key: draftFormKey,
      onDraftChanged: observeDraft,
      loadingDraft: !draftLoaded,
      saveDraft: saveLocalDraft,
      title: _ride
          ? (editing ? l.rideEdit : l.rideCreate)
          : (editing ? l.eventEdit : l.eventCreate),
      submitLabel: editing ? l.listingSaveChanges : l.listingPublish,
      submitKey: const Key('event-submit'),
      enabled:
          user != null && allowed && (editing || scopeAvailable) && photosReady,
      save: save,
      failureMessage: eventFailureMessage,
      isVersionConflict: isListingVersionConflict,
      reviewVersion: editing ? _reviewVersion : null,
      preview: editing
          ? null
          : () => [
              Text(
                title.text.trim(),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (photos.firstOrNull case final cover?)
                PhotoTile(
                  stage: cover.phase == PhotoSlotPhase.local
                      ? PhotoStage.local
                      : PhotoStage.ready,
                  label: l.photoPreview,
                  preview: listingPhotoPreview(cover),
                ),
              Text(description.text.trim()),
              ..._scheduleAndPlace(
                timezone: timezone,
                start: startsAt,
                end: endsAt,
                place: location.text.trim(),
                destination: destination.text.trim(),
                seats: capacity.text.trim(),
              ),
              EditorSnapshotValue(l.listingScope, scopeName(l, scope)),
              EditorSnapshotValue(
                l.listingAudience,
                employee || audience == Audience.community
                    ? l.listingCommunity
                    : l.listingStudents,
              ),
            ],
      sections: [
        if (!allowed && (user != null || editing))
          InlineNotice(
            message: item == null
                ? l.listingForbidden
                : l.listingTransitionConflict,
            tone: NoticeTone.warning,
          ),
        if (item != null)
          FormSection(
            title: item.title,
            description: _ride ? l.rideEditorReadOnly : l.eventEditorReadOnly,
            child: EditorFieldGroup(
              children: [
                Text(item.description),
                EditorSnapshotValue(
                  l.listingScope,
                  scopeName(l, item.visibility),
                ),
                EditorSnapshotValue(
                  l.listingAudience,
                  item.audience == Audience.community
                      ? l.listingCommunity
                      : l.listingStudents,
                ),
              ],
            ),
          )
        else
          FormSection(
            title: l.collectiveEditorDetails,
            child: EditorFieldGroup(
              children: [
                TextFormField(
                  key: const Key('event-title'),
                  controller: title,
                  decoration: InputDecoration(labelText: l.listingTitle),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? l.listingEditorRequired
                      : null,
                ),
                TextFormField(
                  key: const Key('event-description'),
                  controller: description,
                  minLines: 3,
                  maxLines: null,
                  decoration: InputDecoration(labelText: l.listingDescription),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? l.listingEditorRequired
                      : null,
                ),
                categories!.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (error, _) => Column(
                    children: [
                      Text(apiFailureMessage(l, error)),
                      TextButton(
                        onPressed: () =>
                            ref.invalidate(listingCategoriesProvider),
                        child: Text(l.errorRetry),
                      ),
                    ],
                  ),
                  data: (items) => items.isEmpty
                      ? Text(l.listingCategoriesEmpty)
                      : DropdownButtonFormField<String>(
                          key: const Key('event-category'),
                          isExpanded: true,
                          initialValue:
                              items.any((item) => item.id == categoryId)
                              ? categoryId
                              : null,
                          decoration: InputDecoration(
                            labelText: l.listingCategory,
                          ),
                          items: [
                            for (final item in items)
                              DropdownMenuItem(
                                value: item.id,
                                child: Text(item.name),
                              ),
                          ],
                          validator: (value) =>
                              items.any((item) => item.id == value)
                              ? null
                              : l.profileChoose,
                          onChanged: (value) =>
                              setState(() => categoryId = value),
                        ),
                ),
              ],
            ),
          ),
        if (!editing && (widget.clubPageId != null || _clubPageId != null))
          Consumer(
            builder: (context, ref, _) {
              final clubs = ref.watch(editableClubsProvider);
              if (clubs.isLoading) return const LinearProgressIndicator();
              if (clubs.hasError) {
                return Text(apiFailureMessage(l, clubs.error!));
              }
              final items = clubs.value ?? [];
              if (items.isEmpty && _clubPageId == null) {
                return const SizedBox.shrink();
              }
              return DropdownButtonFormField<String>(
                key: ValueKey(items.length),
                initialValue: items.any((club) => club.id == _clubPageId)
                    ? _clubPageId
                    : '',
                decoration: InputDecoration(labelText: l.communityClubTag),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(l.communityNoClubTag),
                  ),
                  for (final club in items)
                    DropdownMenuItem(value: club.id, child: Text(club.name)),
                ],
                onChanged: (value) =>
                    setState(() => _clubPageId = value == '' ? null : value),
              );
            },
          ),
        if (!editing)
          FormSection(
            title: l.listingLocalEventPhotos,
            child: ListingPhotosField(
              enabled: true,
              deferUpload: !online,
              onPickingChanged: (picking) =>
                  setState(() => _pickingPhotos = picking),
            ),
          ),
        FormSection(
          title: l.eventEditorSchedule,
          child: EditorFieldGroup(
            children: [
              EditorDateTimeField(
                label: _ride ? l.rideDepartureTime : l.eventStartsAt,
                value: startsAt,
                timezone: timezone,
                firstDate: firstDate,
                lastDate: lastDate,
                validator: () => startsAt.isAfter(clock.now())
                    ? null
                    : (_ride ? l.rideTimeInvalid : l.eventTimeInvalid),
                onChanged: (value) => setState(() {
                  startsAt = value;
                  if (!endsAt.isAfter(startsAt)) {
                    endsAt = startsAt.add(const Duration(hours: 2));
                  }
                }),
              ),
              if (!_ride)
                EditorDateTimeField(
                  label: l.eventEndsAt,
                  value: endsAt,
                  timezone: timezone,
                  firstDate: firstDate,
                  lastDate: lastDate,
                  validator: () =>
                      endsAt.isAfter(startsAt) ? null : l.eventTimeInvalid,
                  onChanged: (value) => setState(() => endsAt = value),
                ),
            ],
          ),
        ),
        FormSection(
          title: _ride ? l.rideDeparturePlace : l.eventEditorVenue,
          child: TextFormField(
            key: const Key('event-location'),
            controller: location,
            decoration: InputDecoration(
              labelText: _ride ? l.rideDeparturePlace : l.eventLocation,
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? l.listingEditorRequired
                : null,
          ),
        ),
        if (_ride)
          FormSection(
            title: l.rideDestination,
            child: TextFormField(
              key: const Key('ride-destination'),
              controller: destination,
              decoration: InputDecoration(labelText: l.rideDestination),
              validator: (value) => value == null || value.trim().isEmpty
                  ? l.listingEditorRequired
                  : null,
            ),
          ),
        FormSection(
          title: l.eventEditorCapacity,
          description: registered == null
              ? null
              : l.eventEditorRegistered(registered),
          child: TextFormField(
            key: const Key('event-capacity'),
            controller: capacity,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l.eventCapacity,
              errorMaxLines: 6,
            ),
            validator: (value) => eventCapacityError(
              l,
              capacity: int.tryParse(value?.trim() ?? ''),
              registered: registered,
            ),
          ),
        ),
        if (!editing)
          FormSection(
            key: ValueKey(('event-visibility', scopeAvailable)),
            title: l.listingEditorScopeAndAudience,
            child: EditorFieldGroup(
              children: [
                DropdownButtonFormField<Visibility>(
                  key: const Key('event-scope'),
                  isExpanded: true,
                  initialValue: scopeAvailable ? scope : null,
                  decoration: InputDecoration(
                    labelText: l.listingScope,
                    errorText: scopeAvailable
                        ? null
                        : l.itemEditorUnavailableScope,
                  ),
                  items: [
                    for (final value in scopes)
                      DropdownMenuItem(
                        value: value,
                        child: Text(scopeName(l, value)),
                      ),
                  ],
                  onChanged: user == null
                      ? null
                      : (value) => setState(() {
                          scope = value!;
                          _draftScope.choose(user, scope);
                        }),
                ),
                DropdownButtonFormField<Audience>(
                  key: const Key('event-audience'),
                  isExpanded: true,
                  initialValue:
                      user?.accountType == UserOutputAccountType.employee
                      ? Audience.community
                      : audience,
                  decoration: InputDecoration(labelText: l.listingAudience),
                  items: [
                    DropdownMenuItem(
                      value: Audience.students,
                      child: Text(l.listingStudents),
                    ),
                    DropdownMenuItem(
                      value: Audience.community,
                      child: Text(l.listingCommunity),
                    ),
                  ],
                  onChanged:
                      user == null ||
                          user.accountType == UserOutputAccountType.employee
                      ? null
                      : (value) => setState(() => audience = value!),
                ),
              ],
            ),
          ),
        ListingTrustFields(draft: _trust),
      ],
    );
  }
}

/// Loads the event of [id] and opens it in the edit form.
class EventEditScreen extends ConsumerWidget {
  const EventEditScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return ref
        .watch(listingProvider(id))
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(
            appBar: AppBar(title: Text(l.eventEdit)),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(apiFailureMessage(l, error)),
                  TextButton(
                    onPressed: () => ref.invalidate(listingProvider(id)),
                    child: Text(l.errorRetry),
                  ),
                ],
              ),
            ),
          ),
          data: (item) => CreateEventScreen(initial: item),
        );
  }
}

/// Schedule, place and the seat counter of an event card.
class EventSummary extends StatelessWidget {
  const EventSummary({
    required this.listing,
    this.showEmptySeats = false,
    this.alwaysShowZone = false,
    this.showIcons = false,
    super.key,
  });

  final ListingOutput listing;

  /// Whether to show the counter at zero as well.
  ///
  /// Participants get the "no seats left" state from the seat section; the
  /// author needs the counter to see that the last seat has been taken.
  final bool showEmptySeats;
  final bool alwaysShowZone;
  final bool showIcons;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ride = listing.kind == rideKind;
    final startsAt = listing.eventStartsAt;
    final endsAt = listing.eventEndsAt;
    final location = listing.eventLocation;
    final remaining = listing.remainingPlaces;
    String time(DateTime instant) => formatCityTime(
      instant,
      timezone: listing.cityTimezone,
      city: listing.cityTimezone,
      l10n: l,
      includeDate: true,
      alwaysShowZone: alwaysShowZone,
    );
    Widget fact(String label, IconData icon, String key) => showIcons
        ? ScopeBadge(key: Key(key), label: label, icon: icon)
        : Text(label, key: Key(key));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: showIcons ? CampusSpace.sm : 0,
      children: [
        if (ride && startsAt != null)
          fact(
            l.rideDepartureValue(time(startsAt)),
            Icons.schedule_outlined,
            'ride-departure',
          )
        else if (startsAt != null && endsAt != null)
          fact(
            l.eventTimeRange(time(startsAt), time(endsAt)),
            Icons.event_outlined,
            'event-schedule',
          ),
        if (location != null && location.isNotEmpty)
          fact(
            ride
                ? l.rideDeparturePlaceValue(location)
                : l.eventLocationValue(location),
            Icons.place_outlined,
            'event-location-value',
          ),
        if (listing.rideDestination case final destination? when ride)
          fact(
            l.rideDestinationValue(destination),
            Icons.flag_outlined,
            'ride-destination-value',
          ),
        if (ride) Text(l.rideCostNotice),
        if (remaining != null && (remaining > 0 || showEmptySeats))
          fact(
            eventSeatsText(l, remaining),
            Icons.groups_outlined,
            'event-seats-left',
          ),
      ],
    );
  }
}

/// The own seat of an event: sign up, join the queue, or cancel.
class EventSeatSection extends ConsumerStatefulWidget {
  const EventSeatSection({
    required this.listing,
    required this.fresh,
    super.key,
  });

  final ListingOutput listing;
  final bool fresh;

  @override
  ConsumerState<EventSeatSection> createState() => _EventSeatSectionState();
}

class _EventSeatSectionState extends ConsumerState<EventSeatSection> {
  int? _fullRemaining;

  Future<void> _signup(ListingOutput listing, {required bool joinQueue}) async {
    final result = await ref
        .read(campusApiProvider)
        .listings
        .signupEvent(
          listingId: listing.id,
          body: SignupInput(joinQueue: joinQueue),
        );
    if (mounted) {
      setState(() {
        _fullRemaining = result.result == SignupOutputResult.full
            ? result.remainingPlaces
            : null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = eventSeatProvider(widget.listing.id);
    final state = ref.watch(provider);
    return state.when(
      loading: () => const SizedBox.shrink(),
      error: (error, _) => InlineNotice(
        message: eventFailureMessage(l, error),
        tone: NoticeTone.warning,
        action: TextButton(
          onPressed: () => ref.invalidate(provider),
          child: Text(l.errorRetry),
        ),
      ),
      data: (seat) {
        final open = eventSignupOpen(seat.listing, clock.now());
        final canAct = widget.fresh && state is AsyncData;
        final serverFull =
            _fullRemaining != null &&
            seat.status == EventSeatStatus.open &&
            _fullRemaining == seat.listing.remainingPlaces;
        final status = serverFull ? EventSeatStatus.full : seat.status;
        final widgets = <Widget>[];
        switch (status) {
          case EventSeatStatus.registered:
            widgets.add(
              StatusLabel(
                data: StatusViewData(
                  label: l.eventRegistered,
                  tone: NoticeTone.success,
                ),
              ),
            );
            final interaction = seat.interaction;
            if (open && interaction != null) {
              widgets.add(
                WaitlistAction(
                  label: l.eventCancelSignup,
                  buttonKey: const Key('event-cancel-signup'),
                  filled: false,
                  enabled: canAct,
                  failureMessage: eventFailureMessage,
                  run: () async {
                    final reason = await participantCancellationReason(
                      context,
                      ref,
                      listingId: seat.listing.id,
                      interactionId: interaction.id,
                    );
                    await ref
                        .read(campusApiProvider)
                        .listings
                        .transitionInteraction(
                          listingId: seat.listing.id,
                          interactionId: interaction.id,
                          body: TransitionInput(
                            status: InteractionStatus.cancelled,
                            reason: reason,
                          ),
                        );
                    if (context.mounted) {
                      revokeListingGroup(
                        ref,
                        seat.listing.id,
                        signupGroupKind(seat.listing.kind),
                      );
                    }
                  },
                ),
              );
            }
          case EventSeatStatus.queued:
            widgets.add(
              StatusLabel(
                data: StatusViewData(
                  label: l.eventQueued,
                  tone: NoticeTone.warning,
                ),
              ),
            );
            final entry = seat.entry;
            if (entry != null) {
              if (entry.status == WaitlistStatus.offered) {
                widgets.add(
                  PlaceOfferCard(
                    entry: entry,
                    allowChanges: canAct && open,
                    offerHint: l.eventQueueOffer,
                  ),
                );
              } else {
                widgets.add(
                  WaitlistQueueControls(
                    entry: entry,
                    allowChanges: canAct && open,
                  ),
                );
              }
            }
          case EventSeatStatus.full:
            if (open) {
              widgets.addAll([
                InlineNotice(
                  message: serverFull ? l.eventSeatsReserved : l.eventNoSeats,
                  tone: NoticeTone.warning,
                ),
                WaitlistAction(
                  label: l.eventJoinQueue,
                  buttonKey: const Key('event-join-queue'),
                  enabled: canAct,
                  failureMessage: eventFailureMessage,
                  run: () => _signup(seat.listing, joinQueue: true),
                ),
              ]);
            } else {
              widgets.add(Text(l.eventSignupClosed));
            }
          case EventSeatStatus.open:
            if (open) {
              widgets.add(
                WaitlistAction(
                  label: l.eventSignup,
                  buttonKey: const Key('event-signup'),
                  enabled: canAct,
                  failureMessage: eventFailureMessage,
                  run: () => _signup(seat.listing, joinQueue: false),
                ),
              );
            } else {
              widgets.add(Text(l.eventSignupClosed));
            }
        }
        return ListingDetailCard(
          key: Key('event-seat-${status.name}'),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: CampusSpace.sm,
              children: widgets,
            ),
          ],
        );
      },
    );
  }
}

/// The registered participants of an event; shown to its author.
class EventParticipantsList extends ConsumerStatefulWidget {
  const EventParticipantsList({required this.listingId, super.key});

  final String listingId;

  @override
  ConsumerState<EventParticipantsList> createState() =>
      _EventParticipantsListState();
}

class _EventParticipantsListState extends ConsumerState<EventParticipantsList> {
  String? cursor;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = incomingProvider(widget.listingId, cursor);
    return ref
        .watch(provider)
        .when(
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => Column(
            children: [
              Text(apiFailureMessage(l, error)),
              TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(l.errorRetry),
              ),
            ],
          ),
          data: (page) {
            final participants = [
              for (final item in page.items)
                if (item.status == InteractionStatus.accepted) item,
            ];
            return ListingDetailCard(
              children: [
                SectionHeading(title: l.eventParticipants),
                if (participants.isEmpty) Text(l.eventParticipantsEmpty),
                for (final item in participants)
                  ListTile(
                    key: Key('event-participant-${item.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.participantName),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StatusLabel(
                          data: StatusViewData(
                            label: l.eventParticipantRegistered,
                            tone: NoticeTone.success,
                          ),
                        ),
                        if (item.applicantTrust case final trust?)
                          ApplicantTrustSummary(trust: trust),
                      ],
                    ),
                  ),
                if (page.nextPage != null)
                  TextButton(
                    onPressed: () => setState(() => cursor = page.nextPage),
                    child: Text(l.listingsMore),
                  ),
                if (cursor != null)
                  TextButton(
                    onPressed: () => setState(() => cursor = null),
                    child: Text(l.listingsFirst),
                  ),
              ],
            );
          },
        );
  }
}

/// Controls of the event author: edit the schedule while the event is live.
class EventOwnerActions extends ConsumerWidget {
  const EventOwnerActions({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (!eventSignupOpen(item, clock.now())) return const SizedBox.shrink();
    return TextButton.icon(
      key: const Key('event-edit'),
      onPressed: () => context.push('/event/${item.id}/edit'),
      icon: const Icon(Icons.edit_outlined),
      label: Text(item.kind == rideKind ? l.rideEdit : l.eventEdit),
    );
  }
}
