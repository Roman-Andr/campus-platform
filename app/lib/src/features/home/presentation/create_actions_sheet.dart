import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/data/listing_drafts.dart';
import '../../listings/domain/event.dart';
import '../../listings/domain/publication.dart';
import '../../profile/application/my_profile.dart';

/// Feature container uses existing account/scope policy; server still authorizes.
class CreateActionsSheet extends ConsumerWidget {
  const CreateActionsSheet({required this.onChoose, super.key});
  final ValueChanged<String> onChoose;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final canCreate = canCreateEvent(user);
    final drafts = ref.watch(newListingDraftsProvider).value ?? const {};
    final canPublishNotice = isHeadman(user);
    if (!canCreate && drafts.isEmpty) {
      return StatePanel(
        title: l.shellCreate,
        description: user == null
            ? l.shellCreateLoading
            : l.shellCreateUnavailable,
        icon: Icons.info_outline,
      );
    }
    final choices = [
      if (canCreate) ...[
        (l.listingKindGiveaway, '/giveaway/new', Icons.redeem),
        (l.listingKindExchange, '/exchange/new', Icons.swap_horiz),
        (l.listingKindLoan, '/loan/new', Icons.handshake_outlined),
        (l.listingKindSkill, '/skills/new', Icons.school_outlined),
        (l.listingKindHelp, '/help/new', Icons.volunteer_activism_outlined),
      ],
      if (canCreate || drafts.contains(ListingDraftKind.event))
        (l.listingKindEvent, '/event/new', Icons.event_outlined),
      if (canCreate || drafts.contains(ListingDraftKind.purchase))
        (
          l.listingKindPurchase,
          '/purchase/new',
          Icons.shopping_basket_outlined,
        ),
      if (canPublishNotice || drafts.contains(ListingDraftKind.publication))
        (l.listingKindPublication, '/publication/new', Icons.campaign_outlined),
    ];
    return Padding(
      padding: CampusSpace.page,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SectionHeading(title: l.shellCreate),
          for (final (label, path, icon) in choices)
            ListTile(
              key: ValueKey('create-$path'),
              leading: Icon(icon),
              title: Text(label),
              onTap: () => onChoose(path),
            ),
        ],
      ),
    );
  }
}
