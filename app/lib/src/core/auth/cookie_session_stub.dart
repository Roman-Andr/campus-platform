Future<T> lockCookieSession<T>(Future<T> Function() operation) => operation();
