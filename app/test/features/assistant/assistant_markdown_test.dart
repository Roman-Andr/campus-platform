import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/presentation/assistant_markdown.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

Future<void> _show(WidgetTester tester, String data) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 250,
          child: SingleChildScrollView(child: AssistantMarkdown(data)),
        ),
      ),
    ),
  ),
);

class _Launcher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final opened = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

void main() {
  testWidgets('renders Markdown blocks and copies exact code at narrow width', (
    tester,
  ) async {
    const code =
        'print("This intentionally wide code line requires scrolling on phones");';
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _show(tester, '''
# Campus title

1. **First** item
2. Second item

| Long heading for the first column | Long heading for the second column |
| --- | --- |
| First value | Second value |

```dart
$code
```
''');
    expect(find.text('Campus title'), findsOneWidget);
    expect(find.text('First item'), findsOneWidget);
    expect(find.text('First value'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      ),
      findsNWidgets(2),
    );
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(copied, '$code\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps partial markup visible and never loads images', (
    tester,
  ) async {
    await _show(tester, 'An **unfinished');
    expect(find.text('An **unfinished'), findsOneWidget);
    await _show(tester, '''
An **unfinished** sentence

![Image not loaded](https://example.org/remote.png)

![Local file not loaded](file:///local/path)

<img src="https://example.org/other.png">
''');
    expect(find.text('An unfinished sentence'), findsOneWidget);
    expect(find.text('Image not loaded'), findsOneWidget);
    expect(find.text('Local file not loaded'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only an explicitly tapped HTTPS destination opens', (
    tester,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final launcher = _Launcher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    await _show(tester, '[Campus](https://example.org/campus)');
    expect(launcher.opened, isEmpty);
    final horizontalOffset = tester.getTopLeft(find.text('Campus'));
    await tester.tapAt(horizontalOffset + const Offset(7, 7));
    await tester.pump();
    expect(launcher.opened, ['https://example.org/campus']);

    final link = tester
        .widget<MarkdownBody>(find.byType(MarkdownBody))
        .onTapLink!;
    for (final invalid in [
      'javascript:alert(1)',
      'data:text/html,abc',
      'http://example.org',
      'file:///local/path',
      '//example.org',
      'https://name@example.org',
      'https:/no-host',
    ]) {
      link('Not allowed', invalid, '');
    }
    await tester.pump();
    expect(launcher.opened, ['https://example.org/campus']);
  });
}
