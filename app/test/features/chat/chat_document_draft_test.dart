import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/features/chat/application/chat_document_draft.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';

const _types = <XTypeGroup>[];
const _mime = {'pdf': 'application/pdf', 'txt': 'text/plain'};

XFile _file(String name, [int bytes = 3]) =>
    XFile.fromData(Uint8List(bytes), path: name, name: name);

Future<void> _pick(ChatDocumentDraft draft, XFile? source) => draft.pick(
  picker: (_) async => source,
  types: _types,
  mimeByExtension: _mime,
  maxBytes: 8,
);

void main() {
  test(
    'shows only allowed picker metadata without initiating upload',
    () async {
      final draft = ChatDocumentDraft();
      addTearDown(draft.dispose);
      await _pick(draft, _file('report.PDF'));
      final selection = draft.file!;
      expect(selection.name, 'report.PDF');
      expect(selection.mimeType, 'application/pdf');
      expect(selection.size, 3);
      expect(draft.phase, ChatDocumentPhase.draft);
      expect(draft.uploadedId, isNull);

      await _pick(draft, null);
      expect(draft.file, same(selection));
      await _pick(draft, _file('oversize.txt', 9));
      expect(draft.problem, ChatDocumentProblem.tooLarge);
      expect(draft.file, same(selection));
      await _pick(draft, _file('unknown.exe'));
      expect(draft.problem, ChatDocumentProblem.unsupported);
      expect(draft.file, same(selection));
      await _pick(draft, _file('replacement.txt'));
      expect(draft.file!.key, isNot(selection.key));
    },
  );

  test('cancelled or failed transfer retries the same local key', () async {
    final draft = ChatDocumentDraft();
    addTearDown(draft.dispose);
    await _pick(draft, _file('agenda.txt'));
    final keys = <String>[];
    final late = Completer<String>();
    final first = draft.upload((file, cancel, progress) {
      keys.add(file.key);
      progress(1, 3);
      unawaited(cancel.whenCancel.then((_) => late.complete('obsolete')));
      return late.future;
    });
    expect(draft.progress, closeTo(1 / 3, 1e-9));
    draft.cancelUpload();
    expect(await first, isNull);
    expect(draft.phase, ChatDocumentPhase.draft);
    expect(draft.uploadedId, isNull);

    expect(
      await draft.upload((file, cancel, progress) async {
        keys.add(file.key);
        throw StateError('synthetic failure');
      }),
      isNull,
    );
    expect(draft.phase, ChatDocumentPhase.failed);
    final receipt = await draft.upload((file, cancel, progress) async {
      keys.add(file.key);
      return 'receipt';
    });
    expect(keys, hasLength(3));
    expect(keys.toSet(), hasLength(1));
    expect(receipt, 'receipt');
    expect(draft.phase, ChatDocumentPhase.uploaded);
    expect(
      await draft.upload((file, cancel, progress) async {
        fail('An uploaded draft must not upload again for message retry.');
      }),
      receipt,
    );
  });

  test('ending owner scope rejects late picker and delivery results', () async {
    final draft = ChatDocumentDraft();
    addTearDown(draft.dispose);
    final latePick = Completer<XFile?>();
    final picking = draft.pick(
      picker: (_) => latePick.future,
      types: _types,
      mimeByExtension: _mime,
      maxBytes: 8,
    );
    expect(draft.picking, isTrue);
    draft.clear();
    latePick.complete(_file('old-scope.pdf'));
    await picking;
    expect(draft.file, isNull);

    await _pick(draft, _file('other-scope.txt'));
    final lateUpload = Completer<String>();
    final uploading = draft.upload(
      (file, cancel, progress) => lateUpload.future,
    );
    draft.clear();
    lateUpload.complete('old-receipt');
    expect(await uploading, isNull);
    expect(draft.uploadedId, isNull);
    expect(draft.file, isNull);
  });
}
