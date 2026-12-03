import 'dart:io';
import 'dart:typed_data';

import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('checkpoints survive reopening SQLite and are isolated by session and entry', () async {
    final directory = await Directory.systemTemp.createTemp(
      'campus-item-draft',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('campus.sqlite'));
    final form = {
      'kind': 'loan',
      'title': 'Lamp',
      'loanDays': '12',
      'categoryId': 'category-items',
      'attempt': {'key': 'persistent-request-key'},
    };
    final bytes = Uint8List.fromList([1, 2, 3, 4]);

    final first = AppDatabase(NativeDatabase(file));
    try {
      await DriftItemDraftStore(first).save(
        'session-a',
        'loan',
        ItemDraft(form, [(name: 'lamp.jpg', bytes: bytes)]),
      );
    } finally {
      await first.close();
    }

    final second = AppDatabase(NativeDatabase(file));
    addTearDown(second.close);
    final store = DriftItemDraftStore(second);
    expect(await store.load('session-b', 'loan'), isNull);
    expect(await store.load('session-a', 'exchange'), isNull);
    final loaded = (await store.load('session-a', 'loan'))!;
    expect(loaded.form, form);
    expect(loaded.photos.single.name, 'lamp.jpg');
    expect(loaded.photos.single.bytes, bytes);
    await store.remove('session-a', 'loan');
    expect(await store.load('session-a', 'loan'), isNull);
    expect(await second.select(second.listingFeeds).get(), isEmpty);
  });
}
