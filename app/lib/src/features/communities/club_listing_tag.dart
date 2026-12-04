import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/api/mutation_keys.dart';
import '../../core/l10n/l10n.dart';
import '../listings/application/listings.dart';
import 'community_screens.dart';

class ClubListingTagButton extends ConsumerWidget {
  const ClubListingTagButton({required this.item, super.key});

  final ListingOutput item;

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton(
    onPressed: () async {
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _ClubListingTagDialog(item: item),
      );
      if (saved == true && context.mounted) refreshListings(ref);
    },
    child: Text(context.l10n.communityClubTag),
  );
}

class _ClubListingTagDialog extends ConsumerStatefulWidget {
  const _ClubListingTagDialog({required this.item});

  final ListingOutput item;

  @override
  ConsumerState<_ClubListingTagDialog> createState() =>
      _ClubListingTagDialogState();
}

class _ClubListingTagDialogState extends ConsumerState<_ClubListingTagDialog> {
  final _keys = MutationKeys();
  String? _selected;
  bool _saving = false;
  Object? _error;

  Future<void> _save(String pageId, {required bool tagged}) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final intent = '$pageId:$tagged';
    try {
      await ref
          .read(campusApiProvider)
          .communityPages
          .setClubListingTag(
            pageId: pageId,
            body: ClubTagInput(listingId: widget.item.id, tagged: tagged),
            options: Options(headers: {'Idempotency-Key': _keys.of(intent)}),
          );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final clubs = ref.watch(editableClubsProvider);
    final current = widget.item.clubPageId;
    return AlertDialog(
      title: Text(l.communityClubTag),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          clubs.when(
            loading: () => const LinearProgressIndicator(),
            error: (error, _) => Text(apiFailureMessage(l, error)),
            data: (items) => items.isEmpty
                ? Text(l.communityNoEditableClubs)
                : DropdownButtonFormField<String>(
                    initialValue: items.any((club) => club.id == current)
                        ? current
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l.communityClub),
                    items: [
                      for (final club in items)
                        DropdownMenuItem(
                          value: club.id,
                          child: Text(club.name),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (id) => setState(() => _selected = id),
                  ),
          ),
          if (_error case final error?) Text(apiFailureMessage(l, error)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(l.communityCancel),
        ),
        if (current != null)
          TextButton(
            onPressed: _saving ? null : () => _save(current, tagged: false),
            child: Text(l.communityNoClubTag),
          ),
        if (_selected case final selected? when selected != current)
          FilledButton(
            onPressed: _saving ? null : () => _save(selected, tagged: true),
            child: Text(l.communitySave),
          ),
      ],
    );
  }
}
