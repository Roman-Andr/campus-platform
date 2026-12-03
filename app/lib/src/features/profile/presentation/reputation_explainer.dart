import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';

/// Explains the inputs to the server rating without implying that review
/// eligibility or weighting can be determined from the public list.
class ReputationExplainer extends StatelessWidget {
  const ReputationExplainer({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return TextButton.icon(
      onPressed: () => showCampusSheet<void>(
        context: context,
        builder: (context) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: Padding(
              padding: CampusSpace.page,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: CampusSpace.md,
                children: [
                  AccentSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          spacing: CampusSpace.sm,
                          children: [
                            ExcludeSemantics(
                              child: Icon(
                                Icons.shield_outlined,
                                size: CampusGeometry.target,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                            Expanded(
                              child: SectionHeading(
                                title: l.profileReputationTrustTitle,
                              ),
                            ),
                          ],
                        ),
                        Text(l.profileReputationTrustBody),
                      ],
                    ),
                  ),
                  Card(
                    margin: EdgeInsets.zero,
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    child: Padding(
                      padding: CampusSpace.page,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SectionHeading(title: l.profileReputationHow),
                          TimelineEntry(
                            title: l.profileReputationPublishedTitle,
                            detail: l.profileReputationPublishedBody,
                            icon: Icons.event_outlined,
                            accentIcon: true,
                          ),
                          const Divider(),
                          TimelineEntry(
                            title: l.profileReputationMeetingTitle,
                            detail: l.profileReputationMeetingBody,
                            icon: Icons.task_alt,
                            accentIcon: true,
                          ),
                          const Divider(),
                          TimelineEntry(
                            title: l.profileReputationRemoteTitle,
                            detail: l.profileReputationRemoteBody,
                            icon: Icons.video_camera_front_outlined,
                            accentIcon: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  InlineNotice(
                    message: l.profileReputationEligibilityBody,
                    liveRegion: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      icon: const Icon(Icons.info_outline),
      label: Text(l.profileReputationHow),
    );
  }
}
