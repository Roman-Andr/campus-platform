import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

Future<T> lockCookieSession<T>(Future<T> Function() operation) async {
  final navigator = web.window.navigator;
  if (!navigator.hasProperty('locks'.toJS).toDart) return operation();

  late Future<T> result;
  await navigator.locks
      .request(
        'campus.student.cookie-session',
        ((web.Lock? _) {
          result = Future.sync(operation);
          // Keep the Dart result and its original error outside the JS promise.
          return result
              .then<JSAny?>((_) => null, onError: (Object _) => null)
              .toJS;
        }).toJS,
      )
      .toDart;
  return result;
}
