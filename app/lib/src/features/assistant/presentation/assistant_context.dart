import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';

typedef AssistantContextTarget = ({AssistantContextKind kind, String id});

const assistantContextPath = '/chats/assistant';
final _uuid = RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$');

AssistantContextTarget? readAssistantContext(Uri uri) {
  final rawKind = uri.queryParameters['context-kind'];
  final id = uri.queryParameters['context-id'];
  if (id == null || !_uuid.hasMatch(id)) return null;
  for (final kind in [
    AssistantContextKind.listing,
    AssistantContextKind.club,
    AssistantContextKind.booking,
  ]) {
    if (rawKind == kind.toJson()) return (kind: kind, id: id.toLowerCase());
  }
  return null;
}

String? assistantContextLocation(AssistantContextTarget target) =>
    _uuid.hasMatch(target.id)
    ? Uri(
        path: assistantContextPath,
        queryParameters: {
          'context-kind': target.kind.toJson(),
          'context-id': target.id.toLowerCase(),
        },
      ).toString()
    : null;

final assistantContextPreviewProvider = FutureProvider.autoDispose.family((
  ref,
  ({AssistantContextTarget target, String? conversationId}) scope,
) {
  return ref
      .watch(campusApiProvider)
      .assistant
      .previewAssistantContext(
        kind: scope.target.kind,
        targetId: scope.target.id,
        conversationId: scope.conversationId,
      );
});

class AssistantContextButton extends StatelessWidget {
  const AssistantContextButton({
    required this.target,
    this.iconOnly = false,
    super.key,
  });

  final AssistantContextTarget target;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final location = assistantContextLocation(target);
    if (location == null) return const SizedBox.shrink();
    final label = context.l10n.assistantAskAboutCard;
    return iconOnly
        ? IconButton(
            onPressed: () => context.push(location),
            icon: const Icon(Icons.auto_awesome_outlined),
            tooltip: label,
          )
        : TextButton.icon(
            onPressed: () => context.push(location),
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(label),
          );
  }
}
