import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';

@immutable
class TaskCardData {
  const TaskCardData({required this.title, required this.status, this.detail});

  final String title;
  final StatusViewData status;
  final String? detail;
}

/// Presentation only: the screen resolves context, priority and available actions.
class TaskCard extends StatelessWidget {
  const TaskCard({
    required this.data,
    required this.onOpen,
    this.leading,
    this.actions,
    super.key,
  });

  final TaskCardData data;
  final VoidCallback onOpen;
  final Widget? leading;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
            onTap: onOpen,
            child: Padding(
              padding: CampusSpace.page,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (leading case final widget?) ...[
                    ExcludeSemantics(child: widget),
                    const SizedBox(width: CampusSpace.sm),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(data.title, style: theme.textTheme.titleMedium),
                        if (data.detail case final detail?)
                          Text(detail, style: theme.textTheme.bodyMedium),
                        const SizedBox(height: CampusSpace.sm),
                        StatusLabel(data: data.status),
                      ],
                    ),
                  ),
                  const SizedBox(width: CampusSpace.xs),
                  const ExcludeSemantics(child: Icon(Icons.chevron_right)),
                ],
              ),
            ),
          ),
          if (actions case final content?)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CampusSpace.md,
                0,
                CampusSpace.md,
                CampusSpace.sm,
              ),
              child: content,
            ),
        ],
      ),
    );
  }
}
