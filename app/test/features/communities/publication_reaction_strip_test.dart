import 'dart:async';

import 'package:campus/src/features/communities/publication_reaction_strip.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _kinds = [
  (code: 'approved-a', label: 'One', glyph: null),
  (code: 'approved-b', label: 'Two', glyph: null),
];
const _firstAction = Key('publication-reaction-action-approved-a');
const _firstCount = Key('publication-reaction-count-approved-a');
const _retryWrite = Key('publication-reaction-retry-write');
const _read = Key('publication-reaction-read');

final class _Fixture {
  _Fixture({bool topic = false})
    : scope = topic
          ? PublicationReactionScope.forumTopic(
              publicationId: 'topic',
              owner: Object(),
            )
          : PublicationReactionScope.pagePost(
              pageId: 'page',
              publicationId: 'post',
              owner: Object(),
            );

  final PublicationReactionScope scope;
  // Closed by the addTearDown registered in mount.
  // ignore: close_sinks
  final changes = StreamController<void>.broadcast();
  var current = true;
  var nextKey = 0;
  final reads = <CancelToken>[];
  final writes = <({String? desiredKind, String idempotencyKey})>[];
  final writeCancels = <CancelToken>[];
  Future<PublicationReactionSnapshot> Function()? readResult;
  Future<PublicationReactionSnapshot> Function(
    ({String? desiredKind, String idempotencyKey}),
  )?
  writeResult;

  PublicationReactionSnapshot snapshot({
    Map<String, int> counts = const {'approved-a': 2},
    String? own,
    bool canReact = true,
  }) => PublicationReactionSnapshot(
    scope: scope,
    counts: counts,
    ownKind: own,
    canReact: canReact,
  );

  Future<void> mount(
    WidgetTester tester, {
    PublicationReactionSnapshot? initial,
  }) async {
    addTearDown(changes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PublicationReactionStrip(
            scope: scope,
            kinds: _kinds,
            initial: initial,
            sourceIsCurrent: () => current,
            sourceChanges: changes.stream,
            newKey: () => 'key-${++nextKey}',
            read: (incoming, cancel) async {
              expect(incoming, same(scope));
              reads.add(cancel);
              return await readResult?.call() ?? snapshot();
            },
            setReaction: (incoming, intent, cancel) async {
              expect(incoming, same(scope));
              writes.add(intent);
              writeCancels.add(cancel);
              return await writeResult?.call(intent) ?? snapshot();
            },
            labels: (
              load: 'Load reactions',
              retry: 'Retry',
              failed: 'Could not update reactions',
              uncertain: 'The change may already be saved',
              refreshFailed: 'Saved, could not refresh counts',
              unavailable: 'Reactions unavailable',
              count: (label, count) => '$label: $count',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('count-only graduate snapshot exposes no reaction controls', (
    tester,
  ) async {
    final f = _Fixture();
    await f.mount(
      tester,
      initial: f.snapshot(own: 'approved-a', canReact: false),
    );
    expect(find.byKey(_firstCount), findsOneWidget);
    expect(find.text('One 2'), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.byKey(_read), findsNothing);
    expect(f.reads, isEmpty);
    expect(f.writes, isEmpty);
  });

  testWidgets(
    'explicit selection waits for authoritative counts and blocks duplicate taps',
    (tester) async {
      final f = _Fixture(topic: true);
      final result = Completer<PublicationReactionSnapshot>();
      f.writeResult = (_) => result.future;
      await f.mount(tester, initial: f.snapshot());
      expect(f.writes, isEmpty);
      await tester.tap(find.byKey(_firstAction));
      await tester.pump();
      expect(find.text('One 2'), findsOneWidget);
      expect(
        tester.widget<FilterChip>(find.byKey(_firstAction)).selected,
        isFalse,
      );
      expect(
        tester.widget<FilterChip>(find.byKey(_firstAction)).onSelected,
        isNull,
      );
      expect(f.writes.single, (
        desiredKind: 'approved-a',
        idempotencyKey: 'key-1',
      ));
      result.complete(f.snapshot(counts: {'approved-a': 5}, own: 'approved-a'));
      await tester.pumpAndSettle();
      expect(find.text('One 5'), findsOneWidget);
      expect(
        tester.widget<FilterChip>(find.byKey(_firstAction)).selected,
        isTrue,
      );
      expect(f.writes, hasLength(1));
    },
  );

  testWidgets('explicit click on own reaction sends one stable remove intent', (
    tester,
  ) async {
    final f = _Fixture();
    await f.mount(tester, initial: f.snapshot(own: 'approved-a'));
    await tester.tap(find.byKey(_firstAction));
    await tester.pumpAndSettle();
    expect(f.writes.single, (desiredKind: null, idempotencyKey: 'key-1'));
    expect(
      tester.widget<FilterChip>(find.byKey(_firstAction)).selected,
      isFalse,
    );
  });

  testWidgets(
    'ambiguous mutation retries same key then refreshes only on explicit read',
    (tester) async {
      final f = _Fixture();
      var attempt = 0;
      f.writeResult = (_) async {
        if (++attempt == 1) throw TimeoutException('lost synthetic response');
        throw const PublicationReactionFailure(
          PublicationReactionFailureKind.rejected,
        );
      };
      await f.mount(tester, initial: f.snapshot());
      await tester.tap(find.byKey(_firstAction));
      await tester.pumpAndSettle();
      expect(f.writes, hasLength(1));
      expect(find.text('The change may already be saved'), findsOneWidget);
      expect(find.text('One 2'), findsOneWidget);
      expect(f.reads, isEmpty);
      await tester.tap(find.byKey(_retryWrite));
      await tester.pumpAndSettle();
      expect(f.writes, hasLength(2));
      expect(f.writes.last, f.writes.first);
      expect(f.reads, isEmpty);
      await tester.tap(find.byKey(_read));
      await tester.pumpAndSettle();
      expect(f.reads, hasLength(1));
      expect(f.writes, hasLength(2));
    },
  );

  testWidgets('known success with a failed refresh offers only a read', (
    tester,
  ) async {
    final f = _Fixture();
    f.writeResult = (_) async => throw const PublicationReactionFailure(
      PublicationReactionFailureKind.refreshFailed,
    );
    await f.mount(tester, initial: f.snapshot());
    await tester.tap(find.byKey(_firstAction));
    await tester.pumpAndSettle();
    expect(f.writes, hasLength(1));
    expect(find.text('Saved, could not refresh counts'), findsOneWidget);
    expect(find.byKey(_retryWrite), findsNothing);
    await tester.tap(find.byKey(_read));
    await tester.pumpAndSettle();
    expect(f.reads, hasLength(1));
    expect(f.writes, hasLength(1));
  });

  testWidgets('expired uncertain reaction refreshes before any new write', (
    tester,
  ) async {
    final f = _Fixture();
    f.writeResult = (_) async => throw TimeoutException('lost synthetic reply');
    await f.mount(tester, initial: f.snapshot());
    await tester.tap(find.byKey(_firstAction));
    await tester.pumpAndSettle();
    expect(f.writes, hasLength(1));
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(_retryWrite), findsNothing);
    expect(f.reads, isEmpty);
    await tester.tap(find.byKey(_read));
    await tester.pumpAndSettle();
    expect(f.reads, hasLength(1));
    expect(f.writes, hasLength(1));
  });

  testWidgets(
    'visibility loss cancels same-source write and hides old result',
    (tester) async {
      final f = _Fixture();
      final reply = Completer<PublicationReactionSnapshot>();
      f.writeResult = (_) => reply.future;
      await f.mount(tester, initial: f.snapshot());
      await tester.tap(find.byKey(_firstAction));
      await tester.pump();
      f.current = false;
      f.changes.add(null);
      await tester.pumpAndSettle();
      expect(f.writeCancels.single.isCancelled, isTrue);
      reply.complete(
        f.snapshot(counts: {'approved-a': 100}, own: 'approved-a'),
      );
      await tester.pumpAndSettle();
      expect(find.text('One 100'), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
      expect(f.reads, isEmpty);
    },
  );

  testWidgets(
    'nothing reads on mount; a read cannot bind a different publication',
    (tester) async {
      final f = _Fixture();
      final different = _Fixture(topic: true);
      addTearDown(different.changes.close);
      f.readResult = () async => different.snapshot(own: 'approved-a');
      await f.mount(tester);
      expect(f.reads, isEmpty);
      await tester.tap(find.byKey(_read));
      await tester.pumpAndSettle();
      expect(f.reads, hasLength(1));
      expect(find.text('Could not update reactions'), findsOneWidget);
      expect(find.byType(FilterChip), findsNothing);
      expect(f.writes, isEmpty);
    },
  );

  testWidgets('compact strip wraps at 320px and 200% text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final f = _Fixture();
    await f.mount(tester, initial: f.snapshot());
    expect(find.byType(FilterChip), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
