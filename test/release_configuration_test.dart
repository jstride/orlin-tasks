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
      expect(workflow, contains('architecture: x64'), reason: path);
      expect(
        workflow,
        contains('Force ARM64 Dart SDK and engine'),
        reason: path,
      );
      expect(workflow, contains(r'$env:FLUTTER_ROOT'), reason: path);
      expect(
        workflow,
        isNot(contains("steps.flutter.outputs['CACHE-PATH']")),
        reason: path,
      );
    }
  });

  test('production releases generate WinGet manifests for GitHub ZIPs', () {
    final workflow = read('.github/workflows/release.yml');
    final generator = read('tool/release/generate_winget_manifests.ps1');

    expect(workflow, contains('name: Generate WinGet manifests'));
    expect(workflow, contains('WINDOWS_PUBLISHER_NAME'));
    expect(workflow, contains('release-winget'));
    expect(workflow, contains('needs: [preflight, android, windows, winget,'));
    expect(generator, contains("InstallerType: zip"));
    expect(generator, contains('NestedInstallerType: portable'));
    expect(generator, contains('PortableCommandAlias: orlin-tasks'));
    expect(generator, contains('Architecture: x64'));
    expect(generator, contains('Architecture: arm64'));
    expect(generator, contains('releases/download/\$Tag'));
  });

  test('release builds include required platform compatibility settings', () {
    final gradle = read('android/app/build.gradle.kts');
    expect(gradle, contains('isCoreLibraryDesugaringEnabled = true'));
    expect(gradle, contains('coreLibraryDesugaring('));

    final cmake = read('windows/CMakeLists.txt');
    expect(
      cmake,
      contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS'),
    );
  });

  test('Windows binary metadata is suitable for signing policy checks', () {
    final resources = read('windows/runner/Runner.rc');
    expect(
      resources,
      contains('VALUE "CompanyName", "Sindorin Pty Ltd"'),
    );
    expect(resources, contains('VALUE "ProductName", "Orlin Tasks"'));
    expect(resources, contains('VALUE "FileDescription", "Orlin Tasks"'));
  });

  test('project is licensed under MPL 2.0', () {
    expect(read('LICENSE'), startsWith('Mozilla Public License Version 2.0'));
    expect(read('README.md'), contains('Mozilla Public License 2.0'));
    expect(read('pubspec.yaml'), contains('- LICENSE'));
    expect(read('lib/main.dart'), contains('_registerAppLicense()'));
    expect(
      read('lib/app/startup/startup_content.dart'),
      contains('https://github.com/jstride/orlin-tasks'),
    );
    expect(
      read('docs/STORE-RELEASE-CHECKLIST.md'),
      isNot(contains('currently AGPL-3.0')),
    );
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
