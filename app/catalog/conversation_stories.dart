import 'package:campus/src/core/design_system/foundations/tokens.dart';
import 'package:campus/src/core/design_system/patterns/photos.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/chat/presentation/attachment_strip.dart';
import 'package:campus/src/features/chat/presentation/conversation_composer.dart';
import 'package:campus/src/features/chat/presentation/conversation_view.dart';
import 'package:campus/src/features/chat/presentation/message_bubble.dart';
import 'package:campus/src/features/chat/presentation/quote_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:widgetbook/widgetbook.dart';

import 'story_support.dart';

final conversationStories = WidgetbookComponent(
  name: 'Conversation',
  useCases: [
    WidgetbookUseCase(
      name: 'Delivery, history and reply',
      builder: (_) => const ConversationStory(),
    ),
    WidgetbookUseCase(
      name: 'Group and attachments',
      builder: (_) => const ConversationStory(group: true),
    ),
  ],
);

class ConversationStory extends StatefulWidget {
  const ConversationStory({this.group = false, super.key});

  final bool group;

  @override
  State<ConversationStory> createState() => _ConversationStoryState();
}

class _ConversationStoryState extends State<ConversationStory> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  bool _reply = true;

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final group = widget.group;
    final peer = fixture(context, 'Anna Morozova', 'Анна Морозова');
    final listing = fixture(context, 'Desk lamp', 'Настольная лампа');
    final groupTitle = fixture(
      context,
      'Design workshop',
      'Встреча по дизайну',
    );
    final received = fixture(
      context,
      'I can bring the lamp on Friday.',
      'Принесу лампу в пятницу.',
    );
    final rows = group
        ? [
            MessageBubble(
              id: 'group',
              sender: peer,
              text: fixture(
                context,
                'I’ll bring a few sketches to the workshop.',
                'Принесу несколько эскизов на встречу.',
              ),
              time: '10:24',
              highlighted: true,
              onActions: () {},
            ),
            MessageBubble(
              id: 'group-edited',
              mine: true,
              text: fixture(
                context,
                'See you at 18:00!',
                'До встречи в 18:00!',
              ),
              edited: true,
              time: '10:25',
              onActions: () {},
            ),
          ]
        : [
            MessageBubble(
              id: 'incoming',
              text: received,
              time: '13:18',
              delivery: MessageDelivery.read,
              deliveryLabel: l10n.chatIncomingRead,
              onActions: () {},
            ),
            MessageBubble(
              id: 'edited',
              mine: true,
              text: fixture(context, 'At the entrance?', 'У входа?'),
              time: '13:20',
              edited: true,
              quote: const QuotePreview(),
              onActions: () {},
            ),
            MessageBubble(
              id: 'queued',
              mine: true,
              text: fixture(context, 'Is 18:30 OK?', 'В 18:30 удобно?'),
              delivery: MessageDelivery.waiting,
              deliveryLabel: l10n.chatMessageWaiting,
            ),
            MessageBubble(
              id: 'failed',
              mine: true,
              text: fixture(context, 'I’m nearby.', 'Я рядом.'),
              delivery: MessageDelivery.failed,
              deliveryLabel: l10n.chatMessageFailed,
              onRetry: () {},
              onDiscard: () {},
            ),
          ];
    return Scaffold(
      appBar: ConversationHeader(
        title: group ? groupTitle : peer,
        height:
            MediaQuery.textScalerOf(context).scale(CampusGeometry.target) +
            CampusSpace.md,
        group: group,
        subtitle: group ? l10n.chatEventGroup : null,
        onMembers: group ? () {} : null,
        onNotifications: () {},
      ),
      body: ConversationView(
        contextCard: group
            ? null
            : ConversationContextCard(
                title: listing,
                subtitle: l10n.chatListingContext,
                onOpen: () {},
              ),
        messages: MessageList(
          scroll: _scroll,
          messageIds: [for (final row in rows) row.id],
          messageBuilder: (_, index) => rows[index],
          onLoadOlder: group ? null : () {},
        ),
        composer: ConversationComposer(
          input: _input,
          maxLength: 4000,
          canAttach: true,
          group: group,
          onAttach: (_) {},
          onSend: _input.clear,
          quote: !group && _reply
              ? QuotePreview(
                  text: received,
                  sender: peer,
                  onCancel: () => setState(() => _reply = false),
                )
              : null,
          attachments: !group
              ? null
              : AttachmentStrip(
                  children: [
                    ComposerAttachment(
                      stage: PhotoStage.processing,
                      index: 0,
                      label: l10n.photoProcessing,
                      onRemove: () {},
                      preview: const Icon(Icons.image_outlined),
                    ),
                    ComposerAttachment(
                      stage: PhotoStage.failed,
                      index: 1,
                      label: l10n.chatPhotoFailed,
                      onRemove: () {},
                      onRetry: () {},
                      preview: const Icon(Icons.broken_image_outlined),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
