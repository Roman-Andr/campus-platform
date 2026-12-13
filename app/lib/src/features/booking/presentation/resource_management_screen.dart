import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/booking.dart';
import '../domain/resource_hours.dart';

class ResourceManagementScreen extends ConsumerWidget {
  const ResourceManagementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.resourceManagementTitle)),
      body: ref
          .watch(managedResourcesProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => ApiErrorView(
              error: error,
              onRetry: () => ref.invalidate(managedResourcesProvider),
            ),
            data: (data) {
              if (data == null || data.areas.isEmpty) {
                return Center(child: Text(l10n.resourceManagementForbidden));
              }
              Future<void> open([ResourceDetails? resource]) async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) =>
                        ResourceEditor(areas: data.areas, resource: resource),
                  ),
                );
                if (context.mounted) ref.invalidate(managedResourcesProvider);
              }

              final resources = data.items
                  .where(
                    (resource) =>
                        data.areas.any((area) => _areaMatches(area, resource)),
                  )
                  .toList();
              return RefreshIndicator(
                onRefresh: () => ref.refresh(managedResourcesProvider.future),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: Text(l10n.resourceManagementCreate),
                      onTap: open,
                    ),
                    const Divider(),
                    if (resources.isEmpty)
                      ListTile(title: Text(l10n.bookingNoResources)),
                    for (final resource in resources)
                      ListTile(
                        title: Text(
                          Localizations.localeOf(context).languageCode == 'ru'
                              ? resource.nameRu
                              : resource.nameEn,
                        ),
                        subtitle: Text(
                          [
                            for (final area in data.areas)
                              if (_areaMatches(area, resource)) area.name,
                            if (!resource.active)
                              l10n.resourceManagementArchived,
                            if (resource.pendingChange
                                case final PendingResourceChange pending)
                              for (final area in data.areas)
                                if (_areaMatches(area, resource))
                                  _pendingLabel(l10n, pending, area),
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => open(resource),
                      ),
                  ],
                ),
              );
            },
          ),
    );
  }
}

bool _areaMatches(ManagedArea area, ResourceDetails resource) =>
    area.cityId == resource.cityId &&
    area.dormitoryId == resource.dormitoryId &&
    area.facultyId == resource.facultyId;

String _pendingLabel(
  AppLocalizations l10n,
  PendingResourceChange pending,
  ManagedArea area,
) => l10n.resourceManagementPending(
  formatCityTime(
    pending.effectiveAt,
    timezone: area.timezone,
    city: area.name,
    l10n: l10n,
    includeDate: true,
    alwaysShowZone: true,
  ),
);

class _HoursRow {
  _HoursRow({this.weekday = 0, this.opens = '', this.closes = ''});

  int weekday;
  String opens;
  String closes;
}

class ResourceEditor extends ConsumerStatefulWidget {
  const ResourceEditor({required this.areas, this.resource, super.key});

  final List<ManagedArea> areas;
  final ResourceDetails? resource;

  @override
  ConsumerState<ResourceEditor> createState() => _ResourceEditorState();
}

class _ResourceEditorState extends ConsumerState<ResourceEditor> {
  final _form = GlobalKey<FormState>();
  final _keys = MutationKeys();
  late ManagedArea? _area;
  late final List<_HoursRow> _hours;
  late final Map<String, String> _fields;
  Map<String, String> _errors = {};
  String? _message;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final resource = widget.resource;
    final pending = switch (resource?.pendingChange) {
      PendingResourceChange(:final settings) => settings,
      _ => null,
    };
    _area = resource == null
        ? widget.areas.firstOrNull
        : widget.areas.where((area) {
            if (pending == null) return _areaMatches(area, resource);
            return area.cityId == pending.cityId &&
                area.dormitoryId == pending.dormitoryId &&
                area.facultyId == pending.facultyId;
          }).firstOrNull;
    _hours = [
      for (final hours
          in pending?.hours ?? resource?.hours ?? const <OpeningHours>[])
        _HoursRow(
          weekday: hours.weekday,
          opens: formatResourceTime(hours.opens),
          closes: formatResourceTime(hours.closes),
        ),
    ];
    _fields = {
      'name_ru': resource?.nameRu ?? '',
      'name_en': resource?.nameEn ?? '',
      'description': resource?.description ?? '',
      'meeting_capacity': resource?.meetingCapacity?.toString() ?? '',
      'slot_minutes':
          (pending?.slotMinutes ?? resource?.slotMinutes)?.toString() ?? '',
      'consecutive_limit':
          (pending?.consecutiveLimit ?? resource?.consecutiveLimit)
              ?.toString() ??
          '',
      'daily_limit':
          (pending?.dailyLimit ?? resource?.dailyLimit)?.toString() ?? '',
    };
  }

  Future<void> _archive() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.resourceManagementArchive),
        content: Text(l10n.resourceManagementArchiveHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.bookingBack),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.resourceManagementArchive),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final resource = widget.resource!;
    await _write(
      ResourceInput(
        cityId: resource.cityId,
        dormitoryId: resource.dormitoryId,
        facultyId: resource.facultyId,
        nameRu: resource.nameRu,
        nameEn: resource.nameEn,
        description: resource.description,
        meetingCapacity: resource.meetingCapacity,
        hours: resource.hours,
        slotMinutes: resource.slotMinutes,
        consecutiveLimit: resource.consecutiveLimit,
        dailyLimit: resource.dailyLimit,
        active: false,
      ),
      defer: false,
    );
  }

  Future<void> _save() async {
    setState(() {
      _message = null;
    });
    if (!_form.currentState!.validate() || _area == null) return;
    final area = _area!;
    await _write(
      ResourceInput(
        cityId: area.cityId,
        dormitoryId: area.dormitoryId,
        facultyId: area.facultyId,
        nameRu: _fields['name_ru']!.trim(),
        nameEn: _fields['name_en']!.trim(),
        description: _fields['description']!.trim(),
        meetingCapacity: int.tryParse(_fields['meeting_capacity']!.trim()) ?? 0,
        slotMinutes: int.parse(_fields['slot_minutes']!),
        consecutiveLimit: int.parse(_fields['consecutive_limit']!),
        dailyLimit: int.parse(_fields['daily_limit']!),
        active: widget.resource?.active ?? true,
        hours: [
          for (final row in _hours)
            OpeningHours(
              weekday: row.weekday,
              opens: parseResourceTime(row.opens)!,
              closes: parseResourceTime(row.closes)!,
            ),
        ],
      ),
    );
  }

  Future<void> _write(ResourceInput input, {bool defer = true}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _message = null;
      _errors = {};
    });
    final resource = widget.resource;
    final intent = '$defer:${input.toJson()}';
    final options = Options(headers: {idempotencyKeyHeader: _keys.of(intent)});
    final api = ref.read(campusApiProvider).booking;
    try {
      if (resource == null) {
        await api.createBookingResource(body: input, options: options);
      } else {
        await api.updateBookingResource(
          resourceId: resource.id,
          version: resource.version,
          defer: defer,
          body: input,
          options: options,
        );
      }
      if (!mounted) return;
      ref.invalidate(bookingResourcesProvider);
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      final fields = <String, String>{};
      var message = apiFailureMessage(context.l10n, failure);
      if (failure is ProblemFailure) {
        _keys.done(intent);
        for (final field in failure.fieldErrors) {
          final pointer = field.pointer;
          if (pointer != null && pointer.startsWith('#/')) {
            fields[pointer.substring(2)] = field.detail;
          }
        }
        final date = failure.problem.availableAt;
        final zone = _area?.timezone;
        message = failure.problem.detail ?? failure.problem.title;
        if (date != null && zone != null) {
          final label = formatCityTime(
            date,
            timezone: zone,
            city: _area!.name,
            l10n: context.l10n,
            includeDate: true,
            alwaysShowZone: true,
          );
          message = context.l10n.resourceManagementRetryAfter(label);
        }
      }
      setState(() {
        _errors = fields;
        _message = message;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String name, String label, {bool number = false}) {
    final l10n = context.l10n;
    final description = name == 'description';
    final capacity = name == 'meeting_capacity';
    return TextFormField(
      initialValue: _fields[name],
      decoration: InputDecoration(
        labelText: label,
        helperText: capacity
            ? l10n.resourceManagementMeetingCapacityHint
            : null,
        errorText: _errors[name],
      ),
      enabled: !_saving,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      maxLines: description ? 3 : 1,
      onChanged: (value) => setState(() {
        _fields[name] = value;
        _errors.remove(name);
        if (name == 'slot_minutes') {
          _errors.removeWhere((field, _) => field.startsWith('hours/'));
        }
        if (name == 'daily_limit') _errors.remove('consecutive_limit');
      }),
      validator: (value) {
        if (description || (capacity && (value ?? '').trim().isEmpty)) {
          return null;
        }
        if (value == null || value.trim().isEmpty) {
          return l10n.resourceManagementRequired;
        }
        final parsed = int.tryParse(value.trim());
        if (capacity && (parsed == null || parsed < 1 || parsed > 0x7fffffff)) {
          return l10n.resourceManagementMeetingCapacityInvalid;
        }
        if (number && parsed == null) {
          return l10n.resourceManagementInteger;
        }
        return null;
      },
    );
  }

  Widget _timeField(_HoursRow row, int index, {required bool opening}) {
    final l10n = context.l10n;
    final name = 'hours/$index/${opening ? 'opens' : 'closes'}';
    return TextFormField(
      initialValue: opening ? row.opens : row.closes,
      enabled: !_saving,
      decoration: InputDecoration(
        labelText: opening
            ? l10n.resourceManagementOpens
            : l10n.resourceManagementCloses,
        hintText: l10n.resourceManagementTimeFormat,
        errorText: _errors[name],
      ),
      validator: (value) {
        if (value == null || parseResourceTime(value) == null) {
          return l10n.resourceManagementTime;
        }
        return null;
      },
      onChanged: (value) => setState(() {
        if (opening) {
          row.opens = value;
        } else {
          row.closes = value;
        }
        _errors.remove(name);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final resource = widget.resource;
    final weekdays = DateFormat.EEEE(
      Localizations.localeOf(context).toLanguageTag(),
    ).dateSymbols.WEEKDAYS;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          resource == null
              ? l10n.resourceManagementCreate
              : l10n.resourceManagementEdit,
        ),
      ),
      body: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (resource?.pendingChange
                  case final PendingResourceChange pending)
                if (_area case final area?)
                  Text(_pendingLabel(l10n, pending, area)),
              if (_message case final message?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              _field('name_ru', l10n.resourceManagementNameRu),
              _field('name_en', l10n.resourceManagementNameEn),
              _field('description', l10n.resourceManagementDescription),
              _field(
                'meeting_capacity',
                l10n.resourceManagementMeetingCapacity,
                number: true,
              ),
              DropdownButtonFormField<ManagedArea>(
                isExpanded: true,
                initialValue: _area,
                decoration: InputDecoration(
                  labelText: l10n.resourceManagementArea,
                  errorText:
                      _errors['city_id'] ??
                      _errors['dormitory_id'] ??
                      _errors['faculty_id'],
                ),
                items: [
                  for (final area in widget.areas)
                    DropdownMenuItem(value: area, child: Text(area.name)),
                ],
                validator: (value) =>
                    value == null ? l10n.resourceManagementRequired : null,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _area = value),
              ),
              _field('slot_minutes', l10n.resourceManagementStep, number: true),
              _field(
                'consecutive_limit',
                l10n.resourceManagementConsecutive,
                number: true,
              ),
              _field('daily_limit', l10n.resourceManagementDaily, number: true),
              const SizedBox(height: 24),
              Text(
                l10n.resourceManagementHours,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (_area case final area?) Text(area.timezone),
              if (_errors['hours'] case final error?) Text(error),
              for (final (index, row) in _hours.indexed)
                Padding(
                  key: ObjectKey(row),
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              initialValue: row.weekday,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: l10n.resourceManagementDay,
                                errorText: _errors['hours/$index/weekday'],
                              ),
                              items: [
                                for (var day = 0; day < weekdays.length; day++)
                                  DropdownMenuItem(
                                    value: day,
                                    child: Text(
                                      weekdays[(day + 1) % weekdays.length],
                                    ),
                                  ),
                              ],
                              onChanged: _saving
                                  ? null
                                  : (day) => setState(() {
                                      row.weekday = day!;
                                      _errors.remove('hours/$index/weekday');
                                    }),
                            ),
                          ),
                          IconButton(
                            tooltip: l10n.resourceManagementRemoveHours,
                            onPressed: _saving
                                ? null
                                : () => setState(() {
                                    _hours.removeAt(index);
                                    _errors.removeWhere(
                                      (field, _) => field.startsWith('hours'),
                                    );
                                  }),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: _timeField(row, index, opening: true),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _timeField(row, index, opening: false),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => setState(() => _hours.add(_HoursRow())),
                icon: const Icon(Icons.add),
                label: Text(l10n.resourceManagementAddHours),
              ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(l10n.resourceManagementSave),
              ),
              if (resource?.active ?? false)
                OutlinedButton(
                  onPressed: _saving ? null : _archive,
                  child: Text(l10n.resourceManagementArchive),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
