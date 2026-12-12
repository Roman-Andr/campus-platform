import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/assistant_formula_syntax.dart';
import 'assistant_math.dart';

/// Render model output as Markdown, not as web content.
class AssistantMarkdown extends StatelessWidget {
  const AssistantMarkdown(this.answer, {super.key});

  final String answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final text = theme.textTheme;
    return MarkdownBody(
      data: answer,
      selectable: true,
      fitContent: false,
      contextMenuBuilder: (_, editableTextState) =>
          AdaptiveTextSelectionToolbar.editableText(
            editableTextState: editableTextState,
          ),
      styleSheet: MarkdownStyleSheet(
        a: TextStyle(
          color: color.primary,
          decoration: TextDecoration.underline,
        ),
        p: text.bodyMedium,
        code: text.bodyMedium?.copyWith(
          fontFamily: 'monospace',
          backgroundColor: color.surfaceContainerHighest,
        ),
        h1: text.headlineSmall,
        h2: text.titleLarge,
        h3: text.titleMedium,
        h4: text.titleSmall,
        h5: text.titleSmall,
        h6: text.titleSmall,
        listBullet: text.bodyMedium,
        checkbox: TextStyle(color: color.primary),
        blockquote: text.bodyMedium,
        blockquoteDecoration: BoxDecoration(
          color: color.surfaceContainerHighest,
        ),
        codeblockDecoration: BoxDecoration(
          color: color.surfaceContainerHighest,
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: color.outlineVariant)),
        ),
        tableHead: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        tableBody: text.bodyMedium,
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableBorder: TableBorder.all(color: color.outlineVariant),
      ),
      // A model response must not fetch a tracking image or open a local file.
      imageBuilder: (_, _, alt) => Text(alt ?? ''),
      onTapLink: (_, href, _) => unawaited(_openLink(href)),
      inlineSyntaxes: [assistantMathInlineSyntax],
      blockSyntaxes: const [assistantMathBlockSyntax],
      builders: {'pre': _CodeBlockBuilder(), ...assistantMathBuilders()},
    );
  }
}

Future<void> _openLink(String? href) async {
  if (href == null || href.contains(RegExp(r'[\x00-\x20\x7f\\]'))) return;
  final uri = Uri.tryParse(href);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on PlatformException {
    // There may be no browser installed for the current platform.
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent;
    return Padding(
      padding: const EdgeInsets.all(CampusSpace.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              tooltip: context.l10n.assistantCopyCode,
              icon: const Icon(Icons.copy_outlined),
              onPressed: () =>
                  unawaited(Clipboard.setData(ClipboardData(text: code))),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              code,
              style: preferredStyle?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}
