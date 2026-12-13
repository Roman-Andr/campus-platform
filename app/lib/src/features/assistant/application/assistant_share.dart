import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'assistant_share_document.dart';
import 'assistant_share_image.dart';

const _maxShareCodeUnits = 8000;

/// Bound to the in-process authentication generation, never navigation state
/// or a saved user draft. A token refresh preserves the generation; signing
/// out and signing back in (even to the same account) starts a different one.
class AssistantSharedDraft {
  const AssistantSharedDraft(this.owner, this.text)
    : image = null,
      document = null;
  const AssistantSharedDraft.photo(this.owner, this.image)
    : text = '',
      document = null;
  const AssistantSharedDraft.document(this.owner, this.document)
    : text = '',
      image = null;

  final Object owner;
  final String text;
  final AssistantSharedImage? image;
  final AssistantSharedDocumentOffer? document;
}

final assistantSharedDraftProvider =
    NotifierProvider<AssistantSharedInbox, AssistantSharedDraft?>(
      AssistantSharedInbox.new,
    );

class AssistantSharedInbox extends Notifier<AssistantSharedDraft?> {
  @override
  AssistantSharedDraft? build() => null;

  bool offer(Object owner, String text) {
    if (text.length > _maxShareCodeUnits ||
        text.trim().isEmpty ||
        text.contains('\u0000')) {
      return false;
    }
    discardOther(owner);
    if (state != null) return false;
    state = AssistantSharedDraft(owner, text);
    return true;
  }

  bool offerPhoto(Object owner, AssistantSharedImage image) {
    discardOther(owner);
    if (state != null) return false;
    state = AssistantSharedDraft.photo(owner, image);
    return true;
  }

  bool offerDocument(Object owner, AssistantSharedDocumentOffer document) {
    discardOther(owner);
    if (state != null) return false;
    state = AssistantSharedDraft.document(owner, document);
    return true;
  }

  void discardDocument(Object? owner, {String? id}) {
    final current = state;
    final document = current?.document;
    if (document != null &&
        identical(current?.owner, owner) &&
        (id == null || document.id == id)) {
      state = null;
    }
  }

  void discardOther(Object? owner) {
    if (!identical(state?.owner, owner)) state = null;
  }

  bool dismiss(AssistantSharedDraft draft, Object? owner) {
    if (!identical(draft, state) || !identical(draft.owner, owner)) {
      return false;
    }
    state = null;
    return true;
  }
}

/// Shared URLs are plain editable text. This helper never parses or opens a URI.
String? appendAssistantSharedText(String current, String incoming, int limit) {
  final candidate = current.isEmpty ? incoming : '$current\n\n$incoming';
  return candidate.runes.length <= limit ? candidate : null;
}
