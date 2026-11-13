import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) => File(path).readAsStringSync();

  test('release workflows pin actions and the tested Flutter SDK', () {
    for (final path in [
      '.github/workflows/ci.yml',
      '.github/workflows/package.yml',
      '.github/workflows/release.yml',
    ]) {
      final workflow = read(path);
      expect(workflow, contains('FLUTTER_VERSION: 3.47.7'), reason: path);
      expect(
        workflow,
        isNot(contains(RegExp(r'uses: [^\s]+@(v|main|master)\d*\s*$'))),
        reason: '$path must pin actions by commit SHA',
      );
    }
  });

  test('Linux validation declares the integration fixture timezone', () {
    expect(read('.github/workflows/ci.yml'), contains('TZ: Australia/Perth'));
    expect(
      read('.github/workflows/release.yml'),
      contains('TZ: Australia/Perth'),
    );
  });

  test('package and release workflows cover both Windows architectures', () {
    for (final path in [
      '.github/workflows/package.yml',
      '.github/workflows/release.yml',
    ]) {
      final workflow = read(path);
      expect(workflow, contains('windows-2025'), reason: path);
      expect(workflow, contains('windows-11-arm'), reason: path);
      expect(workflow, contains('arch: x64'), reason: path);
      expect(workflow, contains('arch: arm64'), reason: path);
    }
  });

  test('package and release workflows cover Apple Silicon and Intel macOS', () {
    for (final path in [
      '.github/workflows/package.yml',
      '.github/workflows/release.yml',
    ]) {
      final workflow = read(path);
      expect(workflow, contains('macos-15'), reason: path);
      expect(workflow, contains('macos-15-intel'), reason: path);
    }
  });

  test('Android release builds never fall back to the debug signing key', () {
    final gradle = read('android/app/build.gradle.kts');
    expect(gradle, contains('signingConfigs.getByName("release")'));
    expect(gradle, isNot(contains('signingConfigs.getByName("debug")')));
    expect(gradle, contains('rootProject.file("key.properties")'));
  });

  test('release documentation exposes the publisher-owned gates', () {
    final checklist = read('docs/STORE-RELEASE-CHECKLIST.md');
    expect(checklist, contains('ANDROID_KEYSTORE_BASE64'));
    expect(checklist, contains('APPLE_DEVELOPER_ID_P12_BASE64'));
    expect(checklist, contains('SIGNPATH_API_TOKEN'));
    expect(checklist, contains('F-Droid and Obtainium'));
    expect(checklist, contains('Windows Store and direct signing'));
    expect(checklist, contains('macOS direct and Mac App Store'));
  });
}

