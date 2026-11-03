import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('main keeps the Windows key assertion guard', () {
    final mainSource = File('lib/main.dart').readAsStringSync();

    expect(
      mainSource,
      contains("import 'package:orlin_tasks/app/orlin_app.dart';"),
    );
    expect(mainSource, contains('if (Platform.isWindows)'));
    expect(mainSource, contains('WindowsStartupWarmUp('));
    expect(mainSource, contains('child: ProviderScope('));
    expect(
      mainSource,
      matches(RegExp(r'ProviderScope\(\s*child:\s*OrlinApp\(\),?\s*\)')),
    );
    expect(mainSource, contains('_ignoreBenignWindowsAltKeyAssertion();'));
    expect(
      mainSource,
      contains(
        'Attempted to send a key down event when no keys are in keysPressed',
      ),
    );
    expect(mainSource, contains('RawKeyEventDataWindows'));
  });

  test('startup gate keeps onboarding and home content split out', () {
    final startupGate = File('lib/app/startup/startup_screen.dart')
        .readAsStringSync();

    expect(
      startupGate,
      contains("import 'package:orlin_tasks/app/startup/startup_content.dart'"),
    );
    expect(startupGate, isNot(contains('loadLibrary()')));
    expect(startupGate, contains('content.OnboardingScreen'));
    expect(startupGate, contains('content.HomeScreen'));
  });

  test('onboarding and the splash paint the outlined wordmark', () {
    final startupContent = File('lib/app/startup/startup_content.dart')
        .readAsStringSync();
    final main = File('lib/main.dart').readAsStringSync();
    final pubspec = File('pubspec.yaml').readAsStringSync();

    // No bitmap and no font-dependent text for the brand: the wordmark is
    // geometry (lib/app/brand/), so the very first frame cannot fall back to a
    // different typeface.
    expect(startupContent, contains('OrlinWordmark('));
    expect(startupContent, isNot(contains('orlin-wordmark.png')));
    expect(main, contains('OrlinWordmarkPainter('));
    expect(main, isNot(contains('Image.asset')));
    expect(main, isNot(contains("Text(\n                'orlin'")));
    expect(pubspec, isNot(contains('orlin-wordmark')));
    expect(pubspec, isNot(contains('orlin-mark.png')));
    expect(File('lib/app/brand/orlin_brand.dart').existsSync(), isTrue);
  });
}
