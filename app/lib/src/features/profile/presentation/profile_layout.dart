import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: CampusGeometry.readingWidth,
        ),
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: CampusSpace.page,
          itemCount: children.length,
          itemBuilder: (_, index) => children[index],
          separatorBuilder: (_, _) => const SizedBox(height: CampusSpace.md),
        ),
      ),
    ),
  );
}

class ProfileIdentity extends StatelessWidget {
  const ProfileIdentity({
    required this.name,
    required this.accountType,
    required this.portrait,
    this.emailConfirmed = false,
    super.key,
  });

  final String name;
  final Widget accountType;
  final Widget portrait;
  final bool emailConfirmed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final large =
            MediaQuery.textScalerOf(context).scale(CampusSpace.md) >
            CampusSpace.lg;
        final description = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.xs,
          children: [
            Semantics(
              header: true,
              child: Text(
                name,
                style:
                    (large
                            ? theme.textTheme.headlineSmall
                            : theme.textTheme.headlineMedium)
                        ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            DefaultTextStyle.merge(
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              child: accountType,
            ),
            if (emailConfirmed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.mail_outline,
                      size: CampusSpace.md,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: CampusSpace.sm),
                  Expanded(
                    child: Text(context.l10n.profileUniversityEmailConfirmed),
                  ),
                ],
              ),
          ],
        );
        return large || constraints.maxWidth < CampusGeometry.target * 5
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CampusSpace.sm,
                children: [portrait, description],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CampusSpace.md,
                children: [
                  portrait,
                  Expanded(child: description),
                ],
              );
      },
    );
  }
}

class ProfilePortrait extends StatelessWidget {
  const ProfilePortrait({this.image, this.dimension = 104, super.key});

  final Widget? image;
  final double dimension;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: dimension,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
      child: ColoredBox(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child:
            image ??
            const ExcludeSemantics(
              child: Icon(Icons.person_outline, size: CampusGeometry.target),
            ),
      ),
    ),
  );
}

class ProfileSurface extends StatelessWidget {
  const ProfileSurface({
    required this.children,
    this.title,
    this.icon,
    this.color,
    this.padding = CampusSpace.page,
    super.key,
  });

  final List<Widget> children;
  final String? title;
  final IconData? icon;
  final Color? color;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    color: color,
    child: Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: [
          if (title case final title?)
            Row(
              spacing: CampusSpace.sm,
              children: [
                if (icon case final icon?) ExcludeSemantics(child: Icon(icon)),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
              ],
            ),
          ...children,
        ],
      ),
    ),
  );
}

class ProfileFact extends StatelessWidget {
  const ProfileFact({
    required this.icon,
    required this.label,
    this.value,
    this.status,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: ExcludeSemantics(child: Icon(icon)),
    title: Text(label, style: Theme.of(context).textTheme.bodySmall),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        if (value case final value?)
          Text(value, style: Theme.of(context).textTheme.titleSmall),
        ?status,
      ],
    ),
    dense: true,
    visualDensity: VisualDensity.compact,
    minTileHeight: onTap == null ? null : CampusGeometry.target,
    minVerticalPadding: CampusSpace.xs,
    trailing: onTap == null ? null : const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

class ProfileSkillGroup extends StatelessWidget {
  const ProfileSkillGroup({
    required this.label,
    required this.skills,
    super.key,
  });

  final String label;
  final Iterable<String> skills;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: CampusSpace.xs,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      if (skills.isEmpty)
        Text(context.l10n.profileSkillsNone)
      else
        Wrap(
          spacing: CampusSpace.sm,
          runSpacing: CampusSpace.xs,
          children: [
            for (final name in skills)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.cardRadius,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CampusSpace.sm + CampusSpace.xs,
                    vertical: CampusSpace.xs,
                  ),
                  child: Text(name),
                ),
              ),
          ],
        ),
    ],
  );
}
