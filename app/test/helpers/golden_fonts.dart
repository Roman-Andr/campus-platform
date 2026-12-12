import 'package:flutter/services.dart';

Future<void> loadGoldenFonts() async {
  final manrope = FontLoader('Manrope');
  for (final weight in [400, 500, 600, 700]) {
    manrope.addFont(
      rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
    );
  }
  await manrope.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
}
