import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/notification_route.dart';
import 'notifications.dart';

typedef PushReference = ({String id, int sequence});

PushReference? parsePushReference(Object? value) {
  if (value case {'id': final String id, 'sequence': final int sequence}
      when id.isNotEmpty && sequence > 0) {
    return (id: id, sequence: sequence);
  }
  return null;
}

/// Resolve the reference against the authenticated inbox before navigation.
Future<NotificationOutput?> resolvePushReference(
  NotificationsClient api,
  PushReference reference,
  CancelToken cancel,
) async {
  try {
    final page = await api.notificationFeed(
      afterSequence: reference.sequence - 1,
      ascending: true,
      size: 1,
      cancelToken: cancel,
    );
    final first = page.items.firstOrNull;
    if (first?.id == reference.id && first?.sequence == reference.sequence) {
      return first;
    }
  } on DioException {
    // The inbox can retry independently.
  }
  return null;
}

void openPushNotification(
  ProviderContainer container,
  NotificationOutput? item,
) {
  final route = item == null ? null : notificationRoute(item.type, item.params);
  if (route != null && item != null && !item.read) {
    unawaited(
      container
          .read(notificationsFeedProvider.notifier)
          .markRead(item)
          .onError<DioException>((_, _) {}),
    );
  }
  final router = container.read(appRouterProvider);
  final destination = route ?? AppRoutes.notifications;
  if (router.state.uri.toString() != destination) {
    unawaited(router.push(destination));
  }
}
