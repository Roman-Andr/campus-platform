import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../listings/presentation/listings_screens.dart';
import '../../notifications/presentation/notifications_button.dart';

/// Listings feed with its notifications and favorites entry points.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
        actions: [
          const NotificationsButton(),
          IconButton(
            key: const Key('home-favorites'),
            icon: const Icon(Icons.star_border),
            tooltip: l10n.favoritesTitle,
            onPressed: () => context.push('/favorites'),
          ),
        ],
      ),
      body: const FeedBody(),
    );
  }
}
