import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../data/item_draft_store.dart';

/// A local create entry for a skill or a help request.
class ServiceListingDraft {
  ServiceListingDraft(this.store, this.owner, this.entry, ItemDraft? draft)
    : restored = draft?.form ?? const {},
      saved = draft != null;

  final ItemDraftStore store;
  final String owner;
  final String entry;
  final Map<String, Object?> restored;
  bool saved;
  bool _published = false;
  late Map<String, Object?>? pending =
      restored['pending'] as Map<String, Object?>?;

  static const _retryWindow = Duration(
    hours: int.fromEnvironment(
      'CAMPUS_IDEMPOTENCY_KEY_TTL_HOURS',
      defaultValue: 24,
    ),
  );

  Map<String, Object?>? get pendingBody =>
      pending?['body'] as Map<String, Object?>?;

  bool get expired {
    if (pending case final attempt?) {
      final startedAt = DateTime.parse(attempt['startedAt'] as String);
      return !clock.now().isBefore(startedAt.add(_retryWindow));
    }
    return false;
  }

  Future<void> save(Map<String, Object?> form) async {
    await _write(form, pending);
  }

  Future<void> _write(
    Map<String, Object?> form,
    Map<String, Object?>? attempt,
  ) async {
    try {
      await store.save(
        owner,
        entry,
        ItemDraft({...form, 'pending': ?attempt}, const []),
      );
      pending = attempt;
      saved = true;
    } catch (error) {
      throw ServiceDraftWriteFailure(error);
    }
  }

  Future<void> discard() async {
    try {
      await store.remove(owner, entry);
    } catch (error) {
      throw ServiceDraftWriteFailure(error);
    }
  }

  Future<void> publish({
    required Map<String, Object?> form,
    required Map<String, Object?> body,
    required Future<void> Function(Map<String, Object?>, Options) send,
  }) async {
    // If the response arrived but removing the draft failed, retry cleanup.
    if (!_published) {
      if (pending == null) {
        await _write(form, {
          'body': body,
          'key': const Uuid().v7(),
          'startedAt': clock.now().toIso8601String(),
        });
      }
      try {
        await send(
          pendingBody!,
          Options(headers: {idempotencyKeyHeader: pending!['key'] as String}),
        );
        _published = true;
      } catch (error) {
        if (ApiFailure.from(error)
            case ProblemFailure(:final status, :final code)
            when error is DioException &&
                error.requestOptions.attempt == 0 &&
                status >= 400 &&
                status < 500 &&
                status != 408 &&
                code != ProblemCode.idempotencyKeyReused) {
          // A definite first-attempt rejection lets the author correct the form.
          await _write(form, null);
        }
        rethrow;
      }
    }
    await discard();
  }
}

class ServiceDraftWriteFailure implements Exception {
  const ServiceDraftWriteFailure(this.cause);
  final Object cause;
}
