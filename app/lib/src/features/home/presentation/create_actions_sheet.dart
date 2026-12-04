import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../communities/community_screens.dart';
import '../../listings/data/item_draft_store.dart';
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
    final offlineItems =
        user == null &&
        !ref.watch(networkStatusProvider) &&
        ref.watch(authStatusProvider).value ==
            AuthenticationStatus.authenticated;
    final canPublishNotice = canCreate && isHeadman(user);
    final publicationDraft =
        !canPublishNotice &&
        ref
                .watch(
                  itemDraftSessionProvider(('publication', 'create-actions')),
                )
                .value
                ?.$2 !=
            null;
    if (!canCreate && !offlineItems && !publicationDraft) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatePanel(
            title: l.shellCreate,
            description: user == null
                ? l.shellCreateLoading
                : l.shellCreateUnavailable,
            icon: Icons.info_outline,
          ),
          if (user != null)
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: Text(l.communitiesTitle),
              onTap: () => onChoose(communityPath),
            ),
        ],
      );
    }
    final choices = [
      if (canCreate || offlineItems) ...[
        (l.listingKindGiveaway, '/giveaway/new', Icons.redeem),
        (l.listingKindExchange, '/exchange/new', Icons.swap_horiz),
        (l.listingKindLoan, '/loan/new', Icons.handshake_outlined),
      ],
      if (canCreate) ...[
        (l.listingKindSkill, '/skills/new', Icons.school_outlined),
        (l.listingKindHelp, '/help/new', Icons.volunteer_activism_outlined),
        (l.listingKindLostAndFound, '/lost-and-found/new', Icons.manage_search),
      ],
      if (canCreate || offlineItems) ...[
        (l.listingKindEvent, '/event/new', Icons.event_outlined),
        (l.listingKindRide, '/ride/new', Icons.directions_car_outlined),
        (
          l.listingKindPurchase,
          '/purchase/new',
          Icons.shopping_basket_outlined,
        ),
      ],
      if (canPublishNotice || publicationDraft)
        (l.listingKindPublication, '/publication/new', Icons.campaign_outlined),
      if (user != null)
        (l.communitiesTitle, communityPath, Icons.groups_outlined),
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
