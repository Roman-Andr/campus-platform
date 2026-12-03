import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';

Future<void> respondToHelp(WidgetRef ref, String listingId) async {
  await ref
      .read(campusApiProvider)
      .listings
      .respondToHelp(listingId: listingId);
}

Future<void> decideHelpResponse(
  WidgetRef ref,
  InteractionOutput response,
  InteractionStatus status, {
  Options? options,
}) async {
  await ref
      .read(campusApiProvider)
      .listings
      .transitionInteraction(
        listingId: response.listingId,
        interactionId: response.id,
        body: TransitionInput(status: status),
        options: options,
      );
}
