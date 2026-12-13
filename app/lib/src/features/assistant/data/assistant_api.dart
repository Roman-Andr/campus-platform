import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';

final assistantApiProvider = Provider<AssistantApi>(
  (ref) => AssistantApi(ref.watch(campusApiProvider).assistant),
);

const assistantGiveawayPhotoDraftOperation = 'create_giveaway_photo_draft';
const assistantHelpPhotoDraftOperation = 'create_help_photo_draft';

String? assistantPhotoDraftKind(String operation) => switch (operation) {
  assistantGiveawayPhotoDraftOperation => 'giveaway',
  assistantHelpPhotoDraftOperation => 'help',
  _ => null,
};

class AssistantApi {
  const AssistantApi(this._client);

  final AssistantClient _client;

  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) => _client.listAssistantMessages(
    cursor: cursor,
    conversationId: conversationId,
    cancelToken: cancel,
  );

  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => _client.clearAssistantMessages(
    conversationId: conversationId,
    cancelToken: cancel,
    options: Options(headers: {idempotencyKeyHeader: key}),
  );

  Future<AssistantActionCard> selectMeetingOption(
    String turnId,
    String choiceId,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => _client.selectAssistantMeetingOption(
    turnId: turnId,
    choiceId: choiceId,
    conversationId: conversationId,
    cancelToken: cancel,
    options: Options(headers: {idempotencyKeyHeader: key}),
  );

  Future<AssistantActionCard> resolve(
    AssistantActionCard card,
    AssistantDecision decision,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) {
    final options = Options(headers: {idempotencyKeyHeader: key});
    if (decision == AssistantDecision.confirm &&
        (card.operation == 'attach_assistant_photo' ||
            assistantPhotoDraftKind(card.operation) != null)) {
      final photoId = card.parameters.photoId;
      if (photoId == null || conversationId == null) {
        throw StateError('Photo preview or conversation is missing');
      }
      final body = AttachmentApproval(
        conversationId: conversationId,
        photoId: photoId,
      );
      return switch (card.operation) {
        assistantHelpPhotoDraftOperation =>
          _client.confirmAssistantHelpPhotoDraft(
            actionId: card.id,
            body: body,
            options: options,
            cancelToken: cancel,
          ),
        assistantGiveawayPhotoDraftOperation =>
          _client.confirmAssistantPhotoDraft(
            actionId: card.id,
            body: body,
            options: options,
            cancelToken: cancel,
          ),
        _ => _client.confirmAssistantPhoto(
          actionId: card.id,
          body: body,
          options: options,
          cancelToken: cancel,
        ),
      };
    }
    return switch (decision) {
      AssistantDecision.confirm
          when card.operation == 'edit_own_listing_gallery' =>
        _client.confirmAssistantGalleryEdit(
          actionId: card.id,
          options: options,
          conversationId: conversationId,
          cancelToken: cancel,
        ),
      AssistantDecision.confirm when card.parameters.listingEdit != null =>
        _client.confirmAssistantListingEdit(
          actionId: card.id,
          conversationId: conversationId,
          options: options,
          cancelToken: cancel,
        ),
      AssistantDecision.confirm => _client.confirmAssistantAction(
        actionId: card.id,
        conversationId: conversationId,
        options: options,
        cancelToken: cancel,
      ),
      AssistantDecision.reject => _client.rejectAssistantAction(
        actionId: card.id,
        conversationId: conversationId,
        options: options,
        cancelToken: cancel,
      ),
      AssistantDecision.sendDraft => _client.sendAssistantDraft(
        actionId: card.id,
        conversationId: conversationId,
        options: options,
        cancelToken: cancel,
      ),
    };
  }

  Stream<AssistantUpdate> send(
    String text,
    String key,
    CancelToken cancel, {
    List<String> photoIds = const [],
    List<String> reusedPhotoIds = const [],
    String? conversationId,
    AssistantContextRef? context,
    String? documentExcerpt,
    QuoteLocator? quote,
  }) async* {
    final frames = _client.sendAssistantMessage(
      conversationId: conversationId,
      body: AssistantInput(
        text: text,
        context: context,
        photoIds: photoIds.isEmpty ? null : photoIds,
        documentExcerpt: documentExcerpt,
        quote: quote,
        reusedPhotoIds: reusedPhotoIds.isEmpty ? null : reusedPhotoIds,
      ),
      options: Options(headers: {idempotencyKeyHeader: key})
        ..disableRetry = true,
      cancelToken: cancel,
    );
    yield* decodeAssistantFrames(frames);
  }
}

Stream<AssistantUpdate> decodeAssistantFrames(
  Stream<Map<String, Object?>> frames,
) async* {
  await for (final frame in frames) {
    final data = jsonDecode(frame['data'] as String) as Map<String, Object?>;
    switch (frame['event']) {
      case 'delta':
        yield AssistantDelta(data['text'] as String);
      case 'read_call':
        yield AssistantReadCall(data['function'] as String);
      case 'listing':
        yield AssistantListing(data['listing_id'] as String);
      case 'done':
        yield AssistantDone(
          AssistantExchange.fromJson(data['exchange'] as Map<String, Object?>),
        );
        return;
      case 'error':
        throw ProblemFailure(
          Problem.fromJson(data['problem'] as Map<String, Object?>),
        );
    }
  }
  throw const NetworkFailure();
}

enum AssistantDecision { confirm, reject, sendDraft }

sealed class AssistantUpdate {
  const AssistantUpdate();
}

final class AssistantDelta extends AssistantUpdate {
  const AssistantDelta(this.text);
  final String text;
}

final class AssistantDone extends AssistantUpdate {
  const AssistantDone(this.exchange);
  final AssistantExchange exchange;
}

final class AssistantListing extends AssistantUpdate {
  const AssistantListing(this.id);
  final String id;
}

final class AssistantReadCall extends AssistantUpdate {
  const AssistantReadCall(this.name);
  final String name;
}
