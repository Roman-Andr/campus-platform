import 'package:flutter/foundation.dart';

/// The canonical browser and Android App Link, plus an optional Telegram entry.
class ListingLinks {
  const ListingLinks({required this.domain, this.telegramApp});

  factory ListingLinks.fromEnvironment() {
    const domain = String.fromEnvironment('CAMPUS_DOMAIN');
    const bot = String.fromEnvironment('CAMPUS_TELEGRAM_BOT_USERNAME');
    const app = String.fromEnvironment('CAMPUS_TELEGRAM_APP_NAME');
    return ListingLinks(
      domain: domain.isNotEmpty
          ? domain
          : (kIsWeb
                ? Uri.parse(Uri.base.origin).authority
                : 'campus.romanandr.ru'),
      telegramApp: bot.isNotEmpty && app.isNotEmpty
          ? Uri.https('t.me', '/$bot/$app')
          : null,
    );
  }

  static const route = '/listings/:id';
  static const _startPrefix = 'listing_';
  static final _listingId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final String domain;
  final Uri? telegramApp;

  static String location(String id) =>
      Uri(pathSegments: ['', 'listings', id]).toString();

  Uri web(String id) =>
      Uri.https(domain).replace(pathSegments: ['listings', id]);

  String? fromAppLink(Uri uri) {
    if (uri.scheme != 'https' || uri.authority != Uri.https(domain).authority) {
      return null;
    }
    final segments = uri.pathSegments;
    if (segments.length != 2 ||
        segments.first != 'listings' ||
        !_listingId.hasMatch(segments.last)) {
      return null;
    }
    return location(segments.last);
  }

  Uri? telegram(String id) =>
      telegramApp?.replace(queryParameters: {'startapp': '$_startPrefix$id'});

  static String? fromTelegram(String? parameter) {
    if (parameter == null || !parameter.startsWith(_startPrefix)) return null;
    final id = parameter.substring(_startPrefix.length);
    return _listingId.hasMatch(id) ? location(id) : null;
  }
}
