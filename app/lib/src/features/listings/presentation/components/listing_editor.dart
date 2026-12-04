import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/api/network_status.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/time/city_time.dart';
import '../../../../core/widgets/city_date_time_picker.dart';

/// The editor owns transient UI state. The screen supplies valid actions and
/// retains the draft and the version it was based on.
class ListingEditorFrame extends ConsumerStatefulWidget {
  const ListingEditorFrame({
    required this.title,
    required this.submitLabel,
    required this.sections,
    required this.save,
    required this.failureMessage,
    this.enabled = true,
    this.submitKey,
    this.preview,
    this.isVersionConflict,
    this.reviewVersion,
    this.saveDraft,
    this.onDraftChanged,
    this.loadingDraft = false,
    super.key,
  });

  final String title;
  final String submitLabel;
  final List<Widget> sections;
  final Future<void> Function() save;
  final Future<void> Function()? saveDraft;
  final VoidCallback? onDraftChanged;
  final String Function(AppLocalizations, Object) failureMessage;
  final bool enabled;
  final bool loadingDraft;
  final Key? submitKey;
  final List<Widget> Function()? preview;
  final bool Function(Object)? isVersionConflict;
  final Future<bool> Function()? reviewVersion;

  @override
  ConsumerState<ListingEditorFrame> createState() => _ListingEditorFrameState();
}

class _ListingEditorFrameState extends ConsumerState<ListingEditorFrame> {
  final _form = GlobalKey<FormState>();
  final _notice = GlobalKey();
  bool _saving = false;
  bool _savingDraft = false;
  bool _reviewing = false;
  bool _stale = false;
  Object? _error;
  Object? _reviewError;

  bool _validate() {
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isEmpty) return true;
    final field = invalid
        .map((state) => state.context)
        .reduce((first, next) => _topOf(first) <= _topOf(next) ? first : next);
    _focusField(field as Element);
    _reveal(field);
    return false;
  }

  double _topOf(BuildContext context) =>
      (context.findRenderObject() as RenderBox).localToGlobal(Offset.zero).dy;

  bool _focusField(Element element) {
    switch (element.widget) {
      case EditableText(:final focusNode):
        focusNode.requestFocus();
        return true;
      case Focus(focusNode: final node?) when node.canRequestFocus:
        node.requestFocus();
        return true;
    }
    var focused = false;
    element.visitChildElements((child) {
      if (!focused) focused = _focusField(child);
    });
    return focused;
  }

  void _reveal(BuildContext? target) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(target, alignment: 0.15);
      }
    });
  }

  Future<void> _saveDraft() async {
    if (_savingDraft || _saving || _reviewing) return;
    setState(() => _savingDraft = true);
    final l = context.l10n;
    var message = l.listingLocalDraftSaved;
    try {
      await widget.saveDraft!();
    } catch (_) {
      message = l.listingLocalDraftSaveFailed;
    } finally {
      if (mounted) {
        setState(() => _savingDraft = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> _submit() async {
    if (_saving ||
        _savingDraft ||
        _stale ||
        !ref.read(networkStatusProvider) ||
        !_validate()) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stale = widget.isVersionConflict?.call(error) ?? false;
        _error = error;
      });
      _revealNotice();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _revealNotice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _notice.currentContext;
      if (target != null) Scrollable.ensureVisible(target);
    });
  }

  Future<void> _review() async {
    if (_reviewing) return;
    setState(() {
      _reviewing = true;
      _reviewError = null;
    });
    try {
      if (await widget.reviewVersion!() && mounted) {
        setState(() {
          _stale = false;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _reviewError = error);
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final enabled =
        widget.enabled &&
        ref.watch(networkStatusProvider) &&
        !widget.loadingDraft &&
        !_saving &&
        !_savingDraft &&
        !_stale;
    return Form(
      key: _form,
      onChanged: widget.onDraftChanged,
      child: EditorScaffold(
        title: widget.title,
        titleInBody: true,
        sections: [
          if (_error case final error?)
            InlineNotice(
              key: _notice,
              tone: NoticeTone.error,
              message: _stale
                  ? l.listingEditorVersionChanged
                  : l.listingEditorDraftRetained(
                      widget.failureMessage(l, error),
                    ),
              action: _stale && widget.reviewVersion != null
                  ? EditorFieldGroup(
                      children: [
                        if (_reviewError case final failure?)
                          Text(widget.failureMessage(l, failure)),
                        TextButton(
                          onPressed: _reviewing ? null : _review,
                          child: Text(
                            _reviewing
                                ? l.listingEditorLoadingVersion
                                : l.listingEditorViewVersion,
                          ),
                        ),
                      ],
                    )
                  : null,
            ),
          ExcludeFocus(
            excluding: _saving || _reviewing || widget.loadingDraft,
            child: IgnorePointer(
              ignoring: _saving || _reviewing || widget.loadingDraft,
              child: EditorFieldGroup(
                spacing: CampusSpace.md,
                children: widget.sections,
              ),
            ),
          ),
        ],
        actions: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: CampusGeometry.readingWidth,
              ),
              child: EditorFieldGroup(
                children: [
                  BusyAction(
                    key: widget.submitKey,
                    label: widget.submitLabel,
                    busy: _saving,
                    onPressed: enabled ? _submit : null,
                  ),
                  if (widget.saveDraft != null)
                    TextButton(
                      key: const Key('listing-local-draft-save'),
                      onPressed:
                          _saving ||
                              _savingDraft ||
                              _reviewing ||
                              widget.loadingDraft
                          ? null
                          : _saveDraft,
                      child: Text(l.listingSaveDraft),
                    ),
                  if (widget.preview case final preview?)
                    TextButton(
                      onPressed: enabled
                          ? () async {
                              if (!_validate()) return;
                              FocusScope.of(context).unfocus();
                              await showEditorSnapshot(
                                context,
                                title: l.listingEditorPreview,
                                children: preview(),
                              );
                            }
                          : null,
                      child: Text(l.listingEditorPreview),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EditorFieldGroup extends StatelessWidget {
  const EditorFieldGroup({
    required this.children,
    this.spacing = CampusSpace.sm,
    super.key,
  });

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: spacing,
    children: children,
  );
}

class EditorDateTimeField extends StatelessWidget {
  const EditorDateTimeField({
    required this.value,
    required this.timezone,
    required this.firstDate,
    required this.lastDate,
    required this.onChanged,
    required this.validator,
    this.label,
    super.key,
  });

  final DateTime value;
  final String timezone;
  final DateTime firstDate;
  final DateTime lastDate;
  final ValueChanged<DateTime> onChanged;
  final String? Function() validator;
  final String? label;

  @override
  Widget build(BuildContext context) => FormField<bool>(
    initialValue: true,
    validator: (validTime) =>
        validTime == true ? validator() : context.l10n.cityTimeDoesNotExist,
    builder: (field) => EditorFieldGroup(
      children: [
        if (label case final text?)
          Text(text, style: Theme.of(context).textTheme.titleSmall),
        CityDateTimePicker(
          value: value,
          timezone: timezone,
          city: timezone,
          alwaysShowZone: true,
          firstDate: firstDate,
          lastDate: lastDate,
          onChanged: (date) {
            onChanged(date);
            field.didChange(true);
            if (field.hasError) field.validate();
          },
          onInvalidTime: () {
            field.didChange(false);
            field.validate();
          },
        ),
        if (field.errorText case final error?)
          InlineNotice(message: error, tone: NoticeTone.error),
      ],
    ),
  );
}

class EditorSnapshotValue extends StatelessWidget {
  const EditorSnapshotValue(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      Text(value),
    ],
  );
}

Future<bool> showEditorSnapshot(
  BuildContext context, {
  required String title,
  required List<Widget> children,
  String? confirmLabel,
}) async =>
    await showCampusDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: EditorFieldGroup(children: children),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
          if (confirmLabel != null)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
        ],
      ),
    ) ??
    false;

String editorCityTime(AppLocalizations l, DateTime date, String timezone) =>
    formatCityTime(
      date,
      timezone: timezone,
      city: timezone,
      l10n: l,
      includeDate: true,
      alwaysShowZone: true,
    );
