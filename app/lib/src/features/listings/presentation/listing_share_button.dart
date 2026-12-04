import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/listing_links.dart';
import '../domain/event.dart';
import 'listing_poster_dialog.dart';

enum _ShareAction { link, telegram, poster }

class ListingShareButton extends StatelessWidget {
  const ListingShareButton({required this.listing, super.key});

  final ListingOutput listing;

  static bool available(ListingOutput listing) =>
      listing.status != ListingStatus.hidden &&
      listing.status != ListingStatus.draft;

  Future<void> _share(BuildContext context, Uri uri) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (kIsWeb || defaultTargetPlatform == TargetPlatform.android) {
        try {
          await SharePlus.instance.share(
            ShareParams(uri: uri, mailToFallbackEnabled: false),
          );
          return;
        } on Object {
          if (!kIsWeb) rethrow;
          // The web plugin signals unsupported or rejected sharing via errors.
        }
      }
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.listingLinkCopied)));
      }
    } on Object {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.listingShareFailed)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final links = ListingLinks.fromEnvironment();
    final url = links.web(listing.id);
    final telegramUrl = links.telegram(listing.id);
    final hasPoster = usesEventSignup(listing.kind);
    if (telegramUrl == null && !hasPoster) {
      return IconButton(
        tooltip: l.listingShare,
        onPressed: () => _share(context, url),
        icon: const Icon(Icons.share_outlined),
      );
    }
    return PopupMenuButton<_ShareAction>(
      tooltip: l.listingShare,
      icon: const Icon(Icons.share_outlined),
      itemBuilder: (context) => [
        PopupMenuItem(value: _ShareAction.link, child: Text(l.listingShare)),
        if (telegramUrl != null)
          PopupMenuItem(
            value: _ShareAction.telegram,
            child: Text(l.listingShareTelegram),
          ),
        if (hasPoster)
          PopupMenuItem(
            value: _ShareAction.poster,
            child: Text(l.listingPoster),
          ),
      ],
      onSelected: (action) async {
        switch (action) {
          case _ShareAction.link:
            await _share(context, url);
          case _ShareAction.telegram:
            await _share(context, telegramUrl!);
          case _ShareAction.poster:
            await showDialog<void>(
              context: context,
              builder: (_) => ListingPosterDialog(id: listing.id, url: url),
            );
        }
      },
    );
  }
}
