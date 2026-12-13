import 'dart:async';

import 'package:campus/src/core/api/api_client.dart'
    show CommentOutput, PostStatus;
import 'package:campus/src/features/communities/page_comment_thread.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _labels = (
  title: 'Comments',
  close: 'Close',
  empty: 'No comments',
  more: 'More',
  refresh: 'Refresh',
  retry: 'Retry',
  send: 'Send',
  draft: 'Comment',
  reply: 'Reply',
  clearReply: 'Cancel reply',
  deleted: 'Deleted comment',
  hidden: 'Hidden comment',
  quoteUnavailable: 'Quote unavailable',
  readOnly: 'Reading only',
  loadFailed: 'Could not load',
  notAvailable: 'Thread unavailable',
  writeFailed: 'Could not post',
  uncertain: 'May already be posted. Check this thread before starting again.',
  posted: 'Comment posted',
);
const _managementLabels = (
  edit: 'Edit',
  delete: 'Delete',
  hide: 'Hide',
  cancel: 'Cancel',
  save: 'Save',
  confirmDelete: 'Delete this comment?',
  confirmHide: 'Hide this comment?',
  failed: 'Comment action rejected',
  uncertain: 'Comment action may be saved',
);
const _confirm = Key('page-comment-manage-confirm');
const _field = Key('page-comment-draft');
const _send = Key('page-comment-send');

CommentOutput _comment(
  String id, {
  String? parent,
  String? quote,
  String? body = 'Synthetic comment',
  PostStatus status = PostStatus.published,
  bool canEdit = false,
  bool canDelete = false,
  bool canHide = false,
}) => CommentOutput(
  id: id,
  parentId: parent,
  authorId: 'synthetic-reader',
  authorName: 'Reader',
  body: body,
  quote: quote,
  status: status,
  hideSource: null,
  createdAt: DateTime.utc(2026, 12, 13),
  editedAt: null,
  canEdit: canEdit,
  canDelete: canDelete,
  canHide: canHide,
);

final class _Fixture {
  final scope = PageCommentScope(
    pageId: 'page',
    postId: 'post',
    owner: Object(),
  );
  // Registered with addTearDown when the fixture is opened.
  // ignore: close_sinks
  final changes = StreamController<void>.broadcast();
  var active = true;
  var number = 0;
  final reads = <({int offset, CancelToken cancel})>[];
  final writes = <({String body, String? parentId, String key})>[];
  final writesCancelled = <CancelToken>[];
  ReadPageComments read = (_, _, _, _) async =>
      (items: <CommentOutput>[], nextOffset: null, canComment: true);
  WritePageComment write = (_, intent, _) async =>
      _comment('saved', parent: intent.parentId, body: intent.body);

  Future<void> open(
    WidgetTester tester, {
    bool settle = true,
    PageCommentManagement? management,
  }) async {
    addTearDown(changes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('Open thread'),
              onPressed: () => showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) => PageCommentThread(
                  scope: scope,
                  labels: _labels,
                  management: management,
                  sourceIsCurrent: () => active,
                  sourceChanges: changes.stream,
                  newKey: () => 'key-${++number}',
                  read: (supplied, offset, limit, cancel) {
                    expect(supplied, same(scope));
                    expect(limit, 20);
                    reads.add((offset: offset, cancel: cancel));
                    return read(supplied, offset, limit, cancel);
                  },
                  write: (supplied, intent, cancel) {
                    expect(supplied, same(scope));
                    writes.add(intent);
                    writesCancelled.add(cancel);
                    return write(supplied, intent, cancel);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(reads, isEmpty);
    await tester.tap(find.text('Open thread'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
  }
}

void main() {
  testWidgets('opens exact scoped rows and keeps closed thread read-only', (
    tester,
  ) async {
    final f = _Fixture();
    f.read = (_, _, _, _) async => (
      items: [
        _comment('root', body: 'Visible'),
        _comment('hidden', body: 'private', status: PostStatus.hidden),
        _comment('child', parent: 'root', quote: 'Visible quote'),
      ],
      nextOffset: null,
      canComment: false,
    );
    await f.open(tester);
    expect(f.reads.single.offset, 0);
    expect(find.text('Visible'), findsOneWidget);
    expect(find.text('Visible quote'), findsOneWidget);
    expect(find.text('Hidden comment'), findsOneWidget);
    expect(find.text('private'), findsNothing);
    expect(find.text('Reading only'), findsOneWidget);
    expect(find.byKey(_field), findsNothing);
    expect(find.byKey(_send), findsNothing);
    expect(f.writes, isEmpty);
  });

  testWidgets(
    'loads more only explicitly and retries same offset without dropping rows',
    (tester) async {
      final f = _Fixture();
      var retried = false;
      f.read = (_, offset, _, _) async {
        if (offset == 0) {
          return (items: [_comment('root')], nextOffset: 20, canComment: true);
        }
        if (!retried) {
          retried = true;
          throw TimeoutException('synthetic read');
        }
        return (
          items: [_comment('second')],
          nextOffset: null,
          canComment: true,
        );
      };
      await f.open(tester);
      expect(f.reads, hasLength(1));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('page-comment-root')), findsOneWidget);
      expect(find.text('Could not load'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(f.reads.map((value) => value.offset), [0, 20, 20]);
      expect(find.byKey(const Key('page-comment-second')), findsOneWidget);
    },
  );

  testWidgets(
    'only root has reply; explicit Send retains exact parent and plain draft',
    (tester) async {
      final f = _Fixture();
      f.read = (_, _, _, _) async => (
        items: [
          _comment('root', body: 'Root text'),
          _comment('child', parent: 'root'),
        ],
        nextOffset: null,
        canComment: true,
      );
      await f.open(tester);
      expect(find.byKey(const Key('page-comment-reply-child')), findsNothing);
      await tester.tap(find.byKey(const Key('page-comment-reply-root')));
      await tester.pumpAndSettle();
      final field = find.byKey(_field);
      await tester.ensureVisible(field);
      await tester.enterText(field, 'A response');
      await tester.pumpAndSettle();
      expect(f.writes, isEmpty);
      await tester.tap(find.byKey(_send));
      await tester.pumpAndSettle();
      expect(f.writes.single, (
        body: 'A response',
        parentId: 'root',
        key: 'key-1',
      ));
      expect(find.text('Comment posted'), findsOneWidget);
    },
  );

  testWidgets(
    'ambiguous POST retries immutable attempt and does not resubmit on its own',
    (tester) async {
      final f = _Fixture();
      var first = true;
      f.write = (_, intent, _) async {
        if (first) {
          first = false;
          throw TimeoutException('synthetic lost receipt');
        }
        return _comment('saved', body: intent.body);
      };
      await f.open(tester);
      await tester.enterText(find.byKey(_field), 'A draft');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_send));
      await tester.pumpAndSettle();
      expect(f.writes, hasLength(1));
      expect(find.textContaining('May already be posted'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(_field)).readOnly, isTrue);
      await tester.tap(find.byKey(_send));
      await tester.pumpAndSettle();
      expect(f.writes, hasLength(2));
      expect(f.writes.last, f.writes.first);
    },
  );

  testWidgets('an uncertain retry expires without a new write', (tester) async {
    final f = _Fixture();
    f.write = (_, _, _) async =>
        throw TimeoutException('synthetic lost receipt');
    await f.open(tester);
    await tester.enterText(find.byKey(_field), 'A draft');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_send));
    await tester.pumpAndSettle();
    expect(f.writes, hasLength(1));
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(_send), findsNothing);
    expect(find.textContaining('May already be posted'), findsOneWidget);
    expect(f.writes, hasLength(1));
  });

  testWidgets(
    'access revocation during read drops late comments and composer',
    (tester) async {
      final f = _Fixture();
      final gate = Completer<PageCommentPage>();
      f.read = (_, _, _, _) => gate.future;
      await f.open(tester, settle: false);
      f.active = false;
      f.changes.add(null);
      await tester.pumpAndSettle();
      expect(f.reads.single.cancel.isCancelled, isTrue);
      gate.complete((
        items: [_comment('late', body: 'Late private data')],
        nextOffset: null,
        canComment: true,
      ));
      await tester.pumpAndSettle();
      expect(find.text('Late private data'), findsNothing);
      expect(find.byKey(_field), findsNothing);
      expect(find.text('Thread unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'session change during write cannot display receipt or send twice',
    (tester) async {
      final f = _Fixture();
      final gate = Completer<CommentOutput>();
      f.write = (_, _, _) => gate.future;
      await f.open(tester);
      await tester.enterText(find.byKey(_field), 'A draft');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_send));
      await tester.pump();
      expect(f.writes, hasLength(1));
      expect(tester.widget<FilledButton>(find.byKey(_send)).onPressed, isNull);
      f.active = false;
      f.changes.add(null);
      await tester.pumpAndSettle();
      expect(f.writesCancelled.single.isCancelled, isTrue);
      gate.complete(_comment('late-receipt', body: 'Late result'));
      await tester.pumpAndSettle();
      expect(find.text('Late result'), findsNothing);
      expect(find.text('Comment posted'), findsNothing);
      expect(find.byKey(_send), findsNothing);
      expect(f.writes, hasLength(1));
    },
  );
  testWidgets(
    'own edit retains confirmed rejected draft and reloads authority',
    (tester) async {
      final f = _Fixture();
      var edited = false;
      final attempts = <({String commentId, String? body, String key})>[];
      f.read = (_, _, _, _) async => (
        items: [
          _comment(
            'mine',
            body: edited ? 'Canonical edit' : 'Original edit',
            canEdit: true,
          ),
          _comment('other'),
        ],
        nextOffset: null,
        canComment: true,
      );
      await f.open(
        tester,
        management: PageCommentManagement(
          labels: _managementLabels,
          edit: (scope, intent, cancel) async {
            expect(scope, same(f.scope));
            expect(scope.owner, same(f.scope.owner));
            expect(cancel.isCancelled, isFalse);
            attempts.add(intent);
            if (attempts.length == 1) {
              throw const PageCommentFailure(PageCommentFailureKind.rejected);
            }
            edited = true;
          },
        ),
      );
      expect(find.byKey(const Key('page-comment-edit-other')), findsNothing);
      await tester.tap(find.byKey(const Key('page-comment-edit-mine')));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      const field = Key('page-comment-manage-body');
      expect(
        tester.widget<TextField>(find.byKey(field)).controller!.text,
        'Original edit',
      );
      await tester.enterText(find.byKey(field), 'Client draft');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(field)).controller!.text,
        'Client draft',
      );
      expect(f.reads, hasLength(1));
      await tester.tap(find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(attempts, [
        (commentId: 'mine', body: 'Client draft', key: 'key-1'),
        (commentId: 'mine', body: 'Client draft', key: 'key-2'),
      ]);
      expect(f.reads.map((r) => r.offset), [0, 0]);
      expect(find.text('Canonical edit'), findsOneWidget);
      expect(find.text('Original edit'), findsNothing);
    },
  );

  testWidgets(
    'authoritative hide uses confirmation and discards stale quotes',
    (tester) async {
      final f = _Fixture();
      var hidden = false;
      var writes = 0;
      f.read = (_, _, _, _) async => (
        items: [
          if (!hidden)
            _comment('root', body: 'Becomes unavailable', canHide: true),
          _comment(
            'child',
            parent: 'root',
            quote: hidden ? null : 'Old quoted secret',
          ),
        ],
        nextOffset: null,
        canComment: false,
      );
      await f.open(
        tester,
        management: PageCommentManagement(
          labels: _managementLabels,
          hide: (scope, intent, _) async {
            expect(scope, same(f.scope));
            expect(intent, (commentId: 'root', body: null, key: 'key-1'));
            writes++;
            hidden = true;
          },
        ),
      );
      expect(find.byKey(const Key('page-comment-hide-child')), findsNothing);
      expect(find.byKey(const Key('page-comment-delete-root')), findsNothing);
      final hide = find.byKey(const Key('page-comment-hide-root'));
      await tester.tap(hide);
      await tester.pumpAndSettle();
      expect(find.text('Hide this comment?'), findsOneWidget);
      expect(writes, 0);
      await tester.tap(find.byKey(const Key('page-comment-manage-cancel')));
      await tester.pumpAndSettle();
      expect(writes, 0);
      await tester.tap(hide);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_confirm));
      await tester.pumpAndSettle();
      expect(writes, 1);
      expect(f.reads, hasLength(2));
      expect(find.text('Becomes unavailable'), findsNothing);
      expect(find.text('Old quoted secret'), findsNothing);
      expect(find.text('Quote unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'delete cancellation, lost session, and late success stay scoped',
    (tester) async {
      final f = _Fixture();
      final result = Completer<void>();
      CancelToken? pending;
      var writes = 0;
      f.read = (_, _, _, _) async => (
        items: [
          _comment('mine', body: 'Body from previous account', canDelete: true),
        ],
        nextOffset: null,
        canComment: true,
      );
      await f.open(
        tester,
        management: PageCommentManagement(
          labels: _managementLabels,
          delete: (scope, intent, cancel) {
            expect(scope, same(f.scope));
            expect(intent, (commentId: 'mine', body: null, key: 'key-1'));
            writes++;
            pending = cancel;
            return result.future;
          },
        ),
      );
      final delete = find.byKey(const Key('page-comment-delete-mine'));
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.text('Delete this comment?'), findsOneWidget);
      expect(writes, 0);
      await tester.tap(find.byKey(_confirm));
      await tester.pump();
      expect(writes, 1);
      expect(
        tester.widget<FilledButton>(find.byKey(_confirm)).onPressed,
        isNull,
      );
      f.active = false;
      f.changes.add(null);
      await tester.pumpAndSettle();
      expect(pending!.isCancelled, isTrue);
      result.complete();
      await tester.pumpAndSettle();
      expect(f.reads, hasLength(1));
      expect(writes, 1);
      expect(find.text('Body from previous account'), findsNothing);
      expect(delete, findsNothing);
    },
  );

  testWidgets('uncertain delete offers only fresh read before any new write', (
    tester,
  ) async {
    final f = _Fixture();
    var writes = 0;
    f.read = (_, _, _, _) async => (
      items: [if (writes == 0) _comment('mine', canDelete: true)],
      nextOffset: null,
      canComment: true,
    );
    await f.open(
      tester,
      management: PageCommentManagement(
        labels: _managementLabels,
        delete: (_, _, _) async {
          writes++;
          throw TimeoutException('synthetic lost receipt');
        },
      ),
    );
    await tester.tap(find.byKey(const Key('page-comment-delete-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_confirm));
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(f.reads, hasLength(1));
    expect(find.byKey(_send), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(f.reads, hasLength(2));
    expect(writes, 1);
  });
}
