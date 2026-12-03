import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/photos/photo_upload.dart';

part 'listing_photo_draft.g.dart';

enum PhotoSlotPhase { uploading, processing, ready, rejected, failed }

/// One photo of the listing form: a local file being uploaded or a photo
/// already attached on the server.
class PhotoSlot {
  const PhotoSlot({
    required this.key,
    required this.phase,
    this.name = '',
    this.bytes,
    this.progress = 0,
    this.fileId,
    this.previewUrl,
    this.expiresAt,
    this.rejectionReason,
    this.error,
  });

  /// Stable identity in the form; survives retries and reordering.
  final int key;
  final PhotoSlotPhase phase;
  final String name;

  /// Local content for the thumbnail and for a retry.
  final Uint8List? bytes;
  final double progress;
  final String? fileId;
  final DateTime? expiresAt;

  /// Signed preview of a photo attached before the form opened.
  final String? previewUrl;
  final String? rejectionReason;
  final Object? error;

  bool get busy =>
      phase == PhotoSlotPhase.uploading || phase == PhotoSlotPhase.processing;

  PhotoSlot copyWith({
    PhotoSlotPhase? phase,
    double? progress,
    String? fileId,
    DateTime? expiresAt,
    String? rejectionReason,
    Object? error,
  }) => PhotoSlot(
    key: key,
    phase: phase ?? this.phase,
    name: name,
    bytes: bytes,
    progress: progress ?? this.progress,
    fileId: fileId ?? this.fileId,
    previewUrl: previewUrl,
    expiresAt: expiresAt ?? this.expiresAt,
    rejectionReason: rejectionReason,
    error: error,
  );
}

/// Files the form refused before uploading.
class PhotoAddResult {
  const PhotoAddResult({this.overLimit = 0, this.tooLarge = const []});
  final int overLimit;
  final List<String> tooLarge;
  bool get ok => overLimit == 0 && tooLarge.isEmpty;
}

/// Photos of one listing form. Uploads start as soon as files are chosen;
/// a rejected or failed photo never blocks publishing the others.
@riverpod
class ListingPhotoDraft extends _$ListingPhotoDraft {
  var _next = 0;
  final _cancels = <int, CancelToken>{};

  @override
  List<PhotoSlot> build() {
    ref.onDispose(() {
      for (final cancel in _cancels.values) {
        cancel.cancel();
      }
    });
    return const [];
  }

  int get limit => ref.read(photoConfigProvider).listingLimit;

  int get room => limit - state.length;

  /// Ids of processed photos in the chosen order.
  List<String> get readyIds => [
    for (final slot in state)
      if (slot.phase == PhotoSlotPhase.ready) slot.fileId!,
  ];

  bool get busy => state.any((slot) => slot.busy);

  List<Map<String, Object?>> snapshot() => [
    for (final slot in state)
      if (slot.bytes case final bytes?)
        {
          'name': slot.name,
          'bytes': base64Encode(bytes),
          if (slot.phase == PhotoSlotPhase.ready) 'fileId': slot.fileId,
          if (slot.phase == PhotoSlotPhase.ready)
            'expiresAt': slot.expiresAt?.toIso8601String(),
        },
  ];

  void restore(List<Object?> photos) {
    final slots = <PhotoSlot>[];
    for (final photo in photos.take(limit).cast<Map<String, Object?>>()) {
      final expiresAt = DateTime.tryParse(photo['expiresAt'] as String? ?? '');
      final ready =
          photo['fileId'] != null &&
          expiresAt != null &&
          expiresAt.isAfter(clock.now());
      slots.add(
        PhotoSlot(
          key: _next++,
          phase: ready ? PhotoSlotPhase.ready : PhotoSlotPhase.failed,
          name: photo['name'] as String,
          bytes: base64Decode(photo['bytes'] as String),
          fileId: ready ? photo['fileId'] as String : null,
          expiresAt: expiresAt,
        ),
      );
    }
    state = slots;
  }

  bool get allReady =>
      state.every((slot) => slot.phase == PhotoSlotPhase.ready);

  /// Moves expired uploads into the existing retry flow before submission.
  bool expireUploads() {
    final expired = state
        .where(
          (slot) =>
              slot.phase == PhotoSlotPhase.ready &&
              slot.expiresAt?.isAfter(clock.now()) == false,
        )
        .toList();
    for (final slot in expired) {
      _replace(slot.copyWith(phase: PhotoSlotPhase.failed));
    }
    return expired.isNotEmpty;
  }

  /// Shows photos already attached to the listing being edited.
  void attached(List<PhotoOutput> photos) {
    state = [
      for (final photo in photos.take(limit))
        PhotoSlot(
          key: _next++,
          phase: PhotoSlotPhase.ready,
          fileId: photo.id,
          previewUrl: photo.previewUrl,
        ),
    ];
  }

  Future<PhotoAddResult> add(List<XFile> files) async {
    final config = ref.read(photoConfigProvider);
    final tooLarge = <String>[];
    final accepted = <PhotoSlot>[];
    var overLimit = 0;
    for (final file in files) {
      if (accepted.length >= room) {
        overLimit++;
        continue;
      }
      final size = await file.length();
      if (!ref.mounted) return const PhotoAddResult();
      if (size > config.maxBytes || size == 0) {
        tooLarge.add(file.name);
        continue;
      }
      accepted.add(
        PhotoSlot(
          key: _next++,
          phase: PhotoSlotPhase.uploading,
          name: file.name,
          bytes: await file.readAsBytes(),
        ),
      );
      if (!ref.mounted) return const PhotoAddResult();
    }
    state = [...state, ...accepted];
    for (final slot in accepted) {
      unawaited(_upload(slot));
    }
    return PhotoAddResult(overLimit: overLimit, tooLarge: tooLarge);
  }

  void retry(int key) {
    final slot = _slot(key);
    if (slot == null || slot.bytes == null || slot.busy) return;
    final fresh = PhotoSlot(
      key: slot.key,
      phase: PhotoSlotPhase.uploading,
      name: slot.name,
      bytes: slot.bytes,
    );
    _replace(fresh);
    unawaited(_upload(fresh));
  }

  void remove(int key) {
    _cancels.remove(key)?.cancel();
    state = [
      for (final slot in state)
        if (slot.key != key) slot,
    ];
  }

  /// Moves the photo at [from] so that it ends up at index [to].
  void move(int from, int to) {
    final slots = [...state];
    slots.insert(to, slots.removeAt(from));
    state = slots;
  }

  Future<void> _upload(PhotoSlot slot) async {
    final cancel = CancelToken();
    _cancels[slot.key] = cancel;
    try {
      final file = await ref
          .read(photoUploaderProvider)
          .upload(
            slot.bytes!,
            filename: slot.name.isEmpty ? 'photo.jpg' : slot.name,
            cancel: cancel,
            onProgress: (progress) => _update(
              slot.key,
              (s) => s.copyWith(
                phase: PhotoSlotPhase.uploading,
                progress: progress,
              ),
            ),
            onProcessing: () => _update(
              slot.key,
              (s) => s.copyWith(phase: PhotoSlotPhase.processing, progress: 1),
            ),
          );
      _update(
        slot.key,
        (s) => photoFileStatus(file) == PhotoFileStatus.ready
            ? s.copyWith(
                phase: PhotoSlotPhase.ready,
                fileId: file.id,
                expiresAt: file.expiresAt,
              )
            : s.copyWith(
                phase: PhotoSlotPhase.rejected,
                fileId: file.id,
                rejectionReason: file.rejectionReason ?? '',
              ),
      );
    } catch (error) {
      if (cancel.isCancelled) return;
      _update(
        slot.key,
        (s) => s.copyWith(phase: PhotoSlotPhase.failed, error: error),
      );
    } finally {
      if (identical(_cancels[slot.key], cancel)) _cancels.remove(slot.key);
    }
  }

  PhotoSlot? _slot(int key) =>
      state.where((slot) => slot.key == key).firstOrNull;

  void _replace(PhotoSlot next) =>
      state = [for (final slot in state) slot.key == next.key ? next : slot];

  void _update(int key, PhotoSlot Function(PhotoSlot) change) {
    if (!ref.mounted) return;
    final slot = _slot(key);
    if (slot != null) _replace(change(slot));
  }
}
