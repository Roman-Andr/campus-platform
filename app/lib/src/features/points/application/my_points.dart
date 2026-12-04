import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';

final myPointsProvider = FutureProvider.autoDispose<PointsBalance>(
  (ref) => ref.watch(campusApiProvider).points.getMyPoints(),
);

final myPointOperationsProvider = FutureProvider.autoDispose
    .family<PagePointsOperationOutput, String?>(
      (ref, cursor) => ref
          .watch(campusApiProvider)
          .points
          .getMyPointOperations(cursor: cursor),
    );
