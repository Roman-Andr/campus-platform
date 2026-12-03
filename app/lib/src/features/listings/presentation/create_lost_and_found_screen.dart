import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';
import '../domain/lost_and_found.dart';
import 'components/listing_editor.dart';
import 'components/listing_editor_binding.dart';
import 'components/local_listing_draft.dart';
import 'listing_photos.dart';
import 'listings_screens.dart' show scopeName;

class LostAndFoundCreateRoute extends StatelessWidget {
  const LostAndFoundCreateRoute({super.key});

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [listingPhotoDraftProvider.overrideWith(ListingPhotoDraft.new)],
    child: const CreateLostAndFoundScreen(),
  );
}

class CreateLostAndFoundScreen extends ConsumerStatefulWidget {
  const CreateLostAndFoundScreen({super.key});

  @override
  ConsumerState<CreateLostAndFoundScreen> createState() =>
      _CreateLostAndFoundScreenState();
}

class _CreateLostAndFoundScreenState
    extends ConsumerState<CreateLostAndFoundScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _place = TextEditingController();
  final _keys = MutationKeys();
  final _draftScope = ListingDraftScope();
  LostAndFoundDirection _direction = LostAndFoundDirection.lost;
  LostAndFoundCategory _category = LostAndFoundCategory.item;
  LostAndFoundDocument _document = LostAndFoundDocument.studentId;
  Visibility _scope = Visibility.city;
  Audience _audience = Audience.students;
  DateTime? _date;
  bool _pickingPhotos = false;

  bool get _isDocument => _category == LostAndFoundCategory.document;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _publish(UserOutput user, DateTime date) async {
    final photos = ref.read(listingPhotoDraftProvider.notifier);
    if (!_isDocument) {
      if (photos.expireUploads()) return;
      await photos.uploadLocal();
      if (!mounted || !photos.allReady) return;
    }
    final body = LostAndFoundInput(
      direction: _direction,
      category: _category,
      place: _place.text.trim(),
      occurredOn: DateFormat('yyyy-MM-dd', 'en').format(date),
      documentType: _isDocument ? _document : null,
      title: _isDocument ? null : _title.text.trim(),
      description: _isDocument ? null : _description.text.trim(),
      photoIds: _isDocument ? null : photos.readyIds,
      visibility: _scope,
      audience: user.accountType == UserOutputAccountType.employee
          ? Audience.community
          : _audience,
      expectedAreaId: _draftScope.snapshot(user, _scope),
    );
    final intent = jsonEncode(body.toJson());
    final result = await ref
        .read(campusApiProvider)
        .listings
        .publishLostAndFound(
          body: body,
          options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
        );
    if (!mounted) return;
    _keys.done(intent);
    refreshListings(ref);
    context.replace('/listings/${result.id}');
  }

  Widget _textField(
    String label,
    TextEditingController controller, {
    int lines = 1,
  }) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    maxLines: lines,
    validator: (value) => value == null || value.trim().isEmpty
        ? context.l10n.listingEditorCheckField
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final online = ref.watch(networkStatusProvider);
    final scopes = listingEditorScopes(user);
    final cityNow = tz.TZDateTime.from(
      clock.now(),
      cityLocation(user?.cityTimezone ?? 'UTC'),
    );
    final today = DateTime(cityNow.year, cityNow.month, cityNow.day);
    final date = _date ?? today;
    final employee = user?.accountType == UserOutputAccountType.employee;

    return ListingEditorFrame(
      title: l.listingKindLostAndFound,
      submitLabel: l.listingPublish,
      submitKey: const Key('lost-found-publish'),
      enabled:
          online &&
          user?.cityId != null &&
          !date.isAfter(today) &&
          scopes.contains(_scope) &&
          _draftScope.matches(user, _scope) &&
          !_pickingPhotos,
      save: () => _publish(user!, date),
      failureMessage: lostAndFoundFailureMessage,
      sections: [
        DropdownButtonFormField<LostAndFoundDirection>(
          initialValue: _direction,
          items: [
            for (final direction in [
              LostAndFoundDirection.lost,
              LostAndFoundDirection.found,
            ])
              DropdownMenuItem(
                value: direction,
                child: Text(lostAndFoundDirectionLabel(l, direction)),
              ),
          ],
          onChanged: (value) => setState(() => _direction = value!),
        ),
        DropdownButtonFormField<LostAndFoundCategory>(
          key: const Key('lost-found-category'),
          initialValue: _category,
          decoration: InputDecoration(labelText: l.listingCategory),
          items: [
            DropdownMenuItem(
              value: LostAndFoundCategory.item,
              child: Text(l.lostFoundItem),
            ),
            DropdownMenuItem(
              value: LostAndFoundCategory.document,
              child: Text(l.lostFoundDocument),
            ),
          ],
          onChanged: _pickingPhotos
              ? null
              : (value) => setState(() => _category = value!),
        ),
        if (_isDocument) ...[
          DropdownButtonFormField<LostAndFoundDocument>(
            initialValue: _document,
            decoration: InputDecoration(labelText: l.lostFoundDocumentType),
            items: [
              for (final value in LostAndFoundDocumentValue.values)
                DropdownMenuItem(
                  value: LostAndFoundDocumentKnown(value),
                  child: Text(
                    documentTypeLabel(l, LostAndFoundDocumentKnown(value)),
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _document = value!),
          ),
          Text(l.lostFoundPhotosForbidden),
        ] else ...[
          _textField(l.listingTitle, _title),
          _textField(l.listingDescription, _description, lines: 4),
        ],
        _textField(l.lostFoundPlace, _place),
        OutlinedButton.icon(
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text(
            '${l.lostFoundDate} · ${DateFormat.yMMMd(l.localeName).format(date)}',
          ),
          onPressed: () async {
            final selected = await showDatePicker(
              context: context,
              firstDate: DateTime(1),
              initialDate: date.isAfter(today) ? today : date,
              lastDate: today,
            );
            if (selected != null && mounted) setState(() => _date = selected);
          },
        ),
        DropdownButtonFormField<Visibility>(
          initialValue: scopes.contains(_scope) ? _scope : null,
          decoration: InputDecoration(labelText: l.listingScope),
          items: [
            for (final scope in scopes)
              DropdownMenuItem(value: scope, child: Text(scopeName(l, scope))),
          ],
          onChanged: (value) => setState(() {
            _scope = value!;
            _draftScope.choose(user, _scope);
          }),
        ),
        if (!employee)
          DropdownButtonFormField<Audience>(
            initialValue: _audience,
            decoration: InputDecoration(labelText: l.listingAudience),
            items: [
              for (final audience in [Audience.students, Audience.community])
                DropdownMenuItem(
                  value: audience,
                  child: Text(listingEditorAudience(l, audience)),
                ),
            ],
            onChanged: (value) => setState(() => _audience = value!),
          ),
        if (!_isDocument)
          ListingPhotosField(
            enabled: online,
            deferUpload: true,
            onPickingChanged: (value) => setState(() => _pickingPhotos = value),
          ),
      ],
    );
  }
}
