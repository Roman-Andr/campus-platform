import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../listings/presentation/components/listing_editor_binding.dart';
import '../../listings/presentation/listings_screens.dart' show scopeName;
import '../../points/domain/points.dart';

class AssistantPublicationView extends StatelessWidget {
  const AssistantPublicationView(this.preview, {super.key});

  final AssistantListingPreview preview;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scope = scopeName(l, Visibility.fromJson(preview.visibility));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          preview.title,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        SelectableText(preview.description),
        Text('${l.listingCategory}: ${preview.categoryName}'),
        Text('${l.listingScope}: $scope · ${preview.areaName}'),
        Text(
          '${l.listingAudience}: '
          '${listingEditorAudience(l, Audience.fromJson(preview.audience))}',
        ),
        if (preview.helpLocation case final location?)
          Text('${l.helpLocation}: $location'),
        if (preview.deadline case final deadline?)
          Text(
            '${l.helpDeadline}: ${formatCityTime(deadline, timezone: preview.timezone, city: preview.timezone, l10n: l, includeDate: true)}',
          ),
        // Only food giveaways have a deadline in the publication preview.
        if (preview.kind == 'giveaway' && preview.deadline != null)
          Text(l.foodWarning),
        if (preview.kind == 'help')
          Text(
            '${l.listingEditorTerms}: ${switch (preview.pointsDurationMinutes) {
              final minutes? => l.pointsTerms(formatPoints(l, minutes / 60)),
              null => l.pointsModeFree,
            }}',
          ),
      ],
    );
  }
}
