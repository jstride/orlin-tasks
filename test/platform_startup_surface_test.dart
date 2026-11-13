import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('android launch backgrounds use the orlin dark surface', () {
    final launchBackground = File(
      'android/app/src/main/res/drawable/launch_background.xml',
    ).readAsStringSync();
    final launchBackgroundV21 = File(
      'android/app/src/main/res/drawable-v21/launch_background.xml',
    ).readAsStringSync();
    final colors = File(
      'android/app/src/main/res/values/colors.xml',
    ).readAsStringSync();
    final styles = File('android/app/src/main/res/values/styles.xml')
        .readAsStringSync();
    final nightStyles = File('android/app/src/main/res/values-night/styles.xml')
        .readAsStringSync();

    expect(launchBackground, contains('@color/launch_background'));
    expect(launchBackgroundV21, contains('@color/launch_background'));
    expect(colors, contains('<color name="launch_background">#0F1512</color>'));
    expect(launchBackgroundV21, isNot(contains('?android:colorBackground')));
    expect(styles, contains('<item name="android:windowBackground">#0F1512'));
    expect(
      nightStyles,
      contains('<item name="android:windowBackground">#0F1512'),
    );
  });

  test('ios launch and main storyboards use the orlin dark surface', () {
    final launchScreen = File('ios/Runner/Base.lproj/LaunchScreen.storyboard')
        .readAsStringSync();
    final mainStoryboard = File('ios/Runner/Base.lproj/Main.storyboard')
        .readAsStringSync();

    const surfaceRed = 'red="0.05882352941"';
    const surfaceGreen = 'green="0.08235294118"';
    const surfaceBlue = 'blue="0.07058823529"';

    for (final source in [launchScreen, mainStoryboard]) {
      expect(source, contains(surfaceRed));
      expect(source, contains(surfaceGreen));
      expect(source, contains(surfaceBlue));
      expect(source, isNot(contains('white="1"')));
    }
  });
}
