import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';

class ConversationView extends StatelessWidget {
  const ConversationView({
    required this.messages,
    required this.composer,
    this.contextCard,
    this.notices = const [],
    super.key,
  });

  final Widget messages;
  final Widget composer;
  final Widget? contextCard;
  final List<Widget> notices;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [
                  colors.surfaceContainerLow,
                  Color.lerp(colors.surfaceContainerLow, colors.surface, 0.45)!,
                ]
              : [colors.surface, colors.surfaceContainerLow],
        ),
      ),
      child: _layout(),
    );
  }

  Widget _layout() => SafeArea(
    top: false,
    bottom: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: CampusGeometry.readingWidth,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, thread) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (contextCard case final card?)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: thread.maxHeight / 2,
                          ),
                          child: card,
                        ),
                      Expanded(child: messages),
                      if (notices.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: thread.maxHeight / 4,
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            padding: const EdgeInsets.symmetric(
                              horizontal: CampusSpace.md,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: CampusSpace.xs,
                              children: notices,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.65,
                ),
                child: composer,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ConversationContextCard extends StatelessWidget {
  const ConversationContextCard({
    required this.title,
    required this.subtitle,
    required this.onOpen,
    this.group = false,
    this.icon = Icons.article_outlined,
    super.key,
  });

  final String title;
  final String subtitle;
  final VoidCallback onOpen;
  final bool group;
  final IconData icon;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final compact =
          constraints.maxHeight <
          MediaQuery.textScalerOf(context).scale(2 * CampusGeometry.target);
      return SingleChildScrollView(
        primary: false,
        child: Card(
          color: group
              ? CampusColors.of(context).highlightSurface
              : Color.alphaBlend(
                  colors.primary.withValues(alpha: 0.1),
                  colors.surfaceContainerLow,
                ),
          margin: const EdgeInsetsDirectional.fromSTEB(
            CampusSpace.md,
            CampusSpace.sm,
            CampusSpace.md,
            0,
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            minVerticalPadding: compact ? CampusSpace.xs : null,
            leading: Icon(icon, color: colors.onSurface),
            titleTextStyle: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            title: Text(
              title,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              subtitle,
              maxLines: compact ? 1 : null,
              overflow: compact ? TextOverflow.ellipsis : null,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: onOpen,
          ),
        ),
      );
    },
  );
}

class MessageList extends StatelessWidget {
  const MessageList({
    required this.scroll,
    required this.messageIds,
    required this.messageBuilder,
    required this.onLoadOlder,
    this.olderError,
    this.searchCacheExtent,
    super.key,
  });

  final ScrollController scroll;
  final List<String> messageIds;
  final IndexedWidgetBuilder messageBuilder;
  final VoidCallback? onLoadOlder;
  final String? olderError;
  final double? searchCacheExtent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (messageIds.isEmpty) {
      return Center(
        key: const Key('chat-empty'),
        child: Padding(
          padding: CampusSpace.section,
          child: Text(l10n.chatEmpty, textAlign: TextAlign.center),
        ),
      );
    }
    final indices = {
      for (var i = 0; i < messageIds.length; i++) messageIds[i]: i + 1,
    };
    return ListView.builder(
      key: const Key('chat-messages'),
      controller: scroll,
      // The search context is bounded by the history provider. Build the
      // target before Scrollable.ensureVisible receives its key.
      scrollCacheExtent: searchCacheExtent == null
          ? null
          : ScrollCacheExtent.pixels(searchCacheExtent!),
      padding: const EdgeInsets.symmetric(
        horizontal: CampusSpace.md,
        vertical: CampusSpace.sm,
      ),
      itemCount: messageIds.length + 1,
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indices[key.value] : null,
      itemBuilder: (context, index) {
        if (index == 0) {
          return onLoadOlder == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const Key('chat-load-older'),
                        onPressed: onLoadOlder,
                        child: Text(l10n.chatLoadOlder),
                      ),
                      if (olderError case final error?)
                        InlineNotice(
                          key: const Key('chat-older-error'),
                          message: error,
                          tone: NoticeTone.error,
                        ),
                    ],
                  ),
                );
        }
        return KeyedSubtree(
          key: ValueKey(messageIds[index - 1]),
          child: messageBuilder(context, index - 1),
        );
      },
    );
  }
}

class ConversationHeader extends StatelessWidget
    implements PreferredSizeWidget {
  const ConversationHeader({
    required this.title,
    required this.height,
    this.leading,
    this.subtitle,
    this.group = false,
    this.onOpenContext,
    this.onMembers,
    this.onNotifications,
    this.onSharedContent,
    this.onPins,
    this.privacyAction,
    this.summarySettings,
    super.key,
  });

  final String title;
  final double height;
  final Widget? leading;
  final String? subtitle;
  final bool group;
  final VoidCallback? onOpenContext;
  final VoidCallback? onMembers;
  final VoidCallback? onNotifications;
  final VoidCallback? onSharedContent;
  final VoidCallback? onPins;
  final Widget? privacyAction;
  final Widget? summarySettings;

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final actionItems = [
      if (onMembers case final callback?)
        (
          id: 'chat-group-members',
          label: l10n.chatGroupMembers,
          icon: Icons.group_outlined,
          callback: callback,
        ),
      if (onNotifications case final callback?)
        (
          id: 'chat-notifications',
          label: l10n.notificationSettingsChatTitle,
          icon: Icons.notifications_outlined,
          callback: callback,
        ),
      if (onSharedContent case final callback?)
        (
          id: 'chat-shared-open',
          label: l10n.chatSharedTitle,
          icon: Icons.perm_media_outlined,
          callback: callback,
        ),
      if (onPins case final callback?)
        (
          id: 'chat-pins-open',
          label: l10n.chatPinsTitle,
          icon: Icons.push_pin_outlined,
          callback: callback,
        ),
    ];
    final compact =
        onPins != null &&
        MediaQuery.sizeOf(context).width <
            CampusGeometry.target *
                    (actionItems.length +
                        2 +
                        (summarySettings == null ? 0 : 1) +
                        (privacyAction == null ? 0 : 1)) +
                MediaQuery.textScalerOf(context).scale(CampusGeometry.target);
    final heading = LayoutBuilder(
      builder: (context, constraints) {
        // Keep the action targets and the readable title before decoration.
        final minTextWidth = MediaQuery.textScalerOf(context)
            .scale(CampusGeometry.target);
        final titleBudget = onPins == null
            ? minTextWidth
            : minTextWidth + CampusGeometry.target;
        final showAvatar =
            onSharedContent == null ||
            constraints.maxWidth >=
                CampusGeometry.target + CampusSpace.sm + titleBudget;
        return Row(
          children: [
            if (showAvatar) ...[
              ExcludeSemantics(
                child: group
                    ? const CircleAvatar(child: Icon(Icons.groups_outlined))
                    : CampusAvatar(label: title),
              ),
              const SizedBox(width: CampusSpace.sm),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: subtitle == null ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle case final label?)
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
    return AppBar(
      leading: leading,
      toolbarHeight: height,
      titleSpacing: CampusSpace.sm,
      titleTextStyle: theme.textTheme.titleMedium?.copyWith(
        color: theme.colorScheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
      backgroundColor: theme.brightness == Brightness.dark
          ? theme.colorScheme.surfaceContainerLow
          : theme.colorScheme.surface,
      title: onOpenContext == null
          ? heading
          : Tooltip(
              message: l10n.chatOpenContext,
              child: InkWell(onTap: onOpenContext, child: heading),
            ),
      actions: [
        if (compact)
          PopupMenuButton<VoidCallback>(
            key: const Key('chat-header-overflow'),
            tooltip: l10n.moreActions,
            onSelected: (callback) => callback(),
            itemBuilder: (context) => [
              for (final item in actionItems)
                PopupMenuItem(
                  key: ValueKey(item.id),
                  value: item.callback,
                  child: Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          )
        else
          for (final item in actionItems)
            IconButton(
              key: ValueKey(item.id),
              tooltip: item.label,
              icon: Icon(item.icon),
              onPressed: item.callback,
            ),
        ?summarySettings,
        ?privacyAction,
      ],
    );
  }
}
