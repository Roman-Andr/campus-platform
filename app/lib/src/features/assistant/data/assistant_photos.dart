import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/photos/photo_upload.dart';

class AssistantPhotoDraft {
  AssistantPhotoDraft(this.name, this.bytes, {required this.previewAllowed});

  final String name;
  final Uint8List bytes;
  final bool previewAllowed;
  bool _uploadStarted = false;

  /// Editing requires a safe preview and no earlier upload attempt.
  bool get canEdit => previewAllowed && !_uploadStarted;

  bool _rejected = false;
  bool get rejected => _rejected;

  Future<String> uploadWith(
    AssistantPhotos uploader,
    CancelToken cancel,
  ) async {
    if (_rejected) throw const AssistantPhotoRejected();
    _uploadStarted = true;
    try {
      return await uploader.upload(this, cancel);
    } on AssistantPhotoRejected {
      // A new upload cannot repair invalid bytes.
      _rejected = true;
      rethrow;
    }
  }

  AssistantPhotoUpload? _form;
  String _key = const Uuid().v7();
  String _completionKey = const Uuid().v7();

  void reset() {
    _form = null;
    _key = const Uuid().v7();
    _completionKey = const Uuid().v7();
  }
}

abstract interface class AssistantPhotos {
  Future<String> upload(AssistantPhotoDraft draft, CancelToken cancel);
  Future<AssistantPhotoOutput> get(String id, CancelToken cancel);
}

final assistantPhotosProvider = Provider<AssistantPhotos>(
  (ref) => _StorageAssistantPhotos(
    ref.watch(campusApiProvider),
    ref.watch(storageDioProvider),
    ref.watch(photoConfigProvider),
  ),
);

class _StorageAssistantPhotos implements AssistantPhotos {
  _StorageAssistantPhotos(this._api, this._storage, this._config);

  final CampusApi _api;
  final Dio _storage;
  final PhotoConfig _config;

  @override
  Future<AssistantPhotoOutput> get(String id, CancelToken cancel) =>
      _api.assistant.getAssistantPhoto(photoId: id, cancelToken: cancel);

  @override
  Future<String> upload(AssistantPhotoDraft draft, CancelToken cancel) async {
    FileOutput? file;
    if (draft._form case final form?) {
      try {
        file = await _api.photos.getPhotoUpload(
          fileId: form.fileId,
          cancelToken: cancel,
        );
      } on Object catch (error) {
        final failure = ApiFailure.from(error);
        if (failure is! ProblemFailure || failure.status != 404) rethrow;
        // Fall through; an expired upload no longer owns a file.
      }
      if (file != null && clock.now().isBefore(file.expiresAt)) {
        if (photoFileStatus(file) != PhotoFileStatus.pending) {
          return _ready(file, cancel);
        }
        if (!clock.now().isBefore(form.expiresAt)) draft.reset();
      } else {
        draft.reset();
      }
    }

    final form = draft._form ??= await _api.assistant
        .requestAssistantPhotoUpload(
          options: Options(headers: {idempotencyKeyHeader: draft._key}),
          cancelToken: cancel,
        );
    if (!clock.now().isBefore(form.expiresAt)) {
      draft.reset();
      throw const PhotoProcessingTimeout();
    }
    await _storage.post<void>(
      form.url,
      data: FormData.fromMap({
        ...form.fields,
        // S3 requires the bytes field to come last.
        'file': MultipartFile.fromBytes(draft.bytes, filename: draft.name),
      }),
      cancelToken: cancel,
    );
    file = await _api.photos.completePhotoUpload(
      fileId: form.fileId,
      options: Options(headers: {idempotencyKeyHeader: draft._completionKey}),
      cancelToken: cancel,
    );
    return _ready(file, cancel);
  }

  Future<String> _ready(FileOutput file, CancelToken cancel) async {
    final deadline = clock.now().add(_config.processingTimeout);
    while (photoFileStatus(file) == PhotoFileStatus.processing) {
      if (clock.now().isAfter(deadline)) throw const PhotoProcessingTimeout();
      await Future<void>.delayed(_config.pollInterval);
      file = await _api.photos.getPhotoUpload(
        fileId: file.id,
        cancelToken: cancel,
      );
    }
    switch (photoFileStatus(file)) {
      case PhotoFileStatus.ready:
        return file.id;
      case PhotoFileStatus.rejected:
        throw const AssistantPhotoRejected();
      default:
        throw const PhotoProcessingTimeout();
    }
  }
}

final class AssistantPhotoRejected implements Exception {
  const AssistantPhotoRejected();
}
