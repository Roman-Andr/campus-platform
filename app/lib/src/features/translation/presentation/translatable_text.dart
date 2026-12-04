import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../application/translation.dart';

class TranslatableText extends ConsumerWidget {
  const TranslatableText({
    required this.original,
    required this.objectId,
    required this.source,
    this.buildText = _plainText,
    this.actionColor,
    super.key,
  });

  final String original;
  final String? objectId;
  final TranslationSource source;
  final Widget Function(BuildContext, String) buildText;
  final Color? actionColor;

  static Widget _plainText(BuildContext context, String text) => Text(text);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = objectId;
    final language = Localizations.localeOf(context).languageCode;
    if (id == null || !needsTranslation(original, language)) {
      return buildText(context, original);
    }
    final status = ref.watch(translationAvailableProvider);
    if (status.isLoading || status.asData?.value != true) {
      return buildText(context, original);
    }
    return _TranslationControl(
      key: ValueKey((id, original, source, language)),
      request: TranslationRequest(
        source: source,
        objectId: id,
        targetLanguage: language == 'ru'
            ? TranslationLanguage.ru
            : TranslationLanguage.en,
      ),
      text: this,
    );
  }
}

class _TranslationControl extends ConsumerStatefulWidget {
  const _TranslationControl({
    required this.request,
    required this.text,
    super.key,
  });

  final TranslationRequest request;
  final TranslatableText text;

  @override
  ConsumerState<_TranslationControl> createState() =>
      _TranslationControlState();
}

class _TranslationControlState extends ConsumerState<_TranslationControl> {
  CancelToken? _cancel;
  String? _translated;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_translated != null) {
      setState(() => _translated = null);
      return;
    }
    final cancel = CancelToken();
    final request = widget.request;
    setState(() => _cancel = cancel);
    try {
      final translated = await translateText(
        ref.read(campusApiProvider),
        request,
        cancel,
      );
      if (mounted) setState(() => _translated = translated);
    } on Object catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      final code = failure is ProblemFailure ? failure.code : null;
      final l10n = context.l10n;
      final message = switch (code) {
        ProblemCode.aiConsentRequired => l10n.translationConsentRequired,
        ProblemCode.aiQuotaExceeded => l10n.translationQuotaExceeded,
        ProblemCode.aiUnavailable => l10n.translationUnavailable,
        _ => null,
      };
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(message ?? apiFailureMessage(l10n, error))),
      );
      if (message != null) ref.invalidate(translationAvailableProvider);
    } finally {
      if (mounted) setState(() => _cancel = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        text.buildText(context, _translated ?? text.original),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: text.actionColor),
          onPressed: _cancel == null ? _toggle : null,
          child: Text(
            _translated == null ? l10n.translateText : l10n.showOriginalText,
          ),
        ),
      ],
    );
  }
}
