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
      expect(workflow, contains('FLUTTER_VERSION: 3.50.0'), reason: path);
      expect(
        workflow,
        isNot(contains(RegExp(r'uses: [^\s]+@(v|main|master)\d*\s*$'))),
        reason: '$path must pin actions by commit SHA',
      );
    }
  });

  test('package rehearsal runs on main pushes and on demand', () {
    final workflow = read('.github/workflows/package.yml');
    final triggers = RegExp(
      r'^on:\r?\n((?: +[^\r\n]+\r?\n)+)',
      multiLine: true,
    ).firstMatch(workflow)!.group(1)!;

    expect(triggers, contains('  push:'));
    expect(triggers, contains('    branches: [main]'));
    expect(triggers, contains('  workflow_dispatch:'));
    expect(triggers, isNot(contains('  schedule:')));
  });

  test('Linux validation declares the integration fixture timezone', () {
    expect(read('.github/workflows/ci.yml'), contains('TZ: Australia/Perth'));
    expect(
      read('.github/workflows/release.yml'),
      contains('TZ: Australia/Perth'),
    );
  });

  test('package and release workflows cover both Windows architectures', () {
    final armSetup = read('tool/release/prepare_windows_arm64.ps1');
    expect(armSetup, contains(r'$env:FLUTTER_ROOT'));
    expect(armSetup, contains('windows_arm64'));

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
      expect(workflow, contains('prepare_windows_arm64.ps1'), reason: path);
      expect(
        workflow,
        isNot(contains("steps.flutter.outputs['CACHE-PATH']")),
        reason: path,
      );
    }
  });

  test('developer builds skip Microsoft Store packaging', () {
    final workflow = read('.github/workflows/package.yml')
        .replaceAll('\r\n', '\n');
    const skipPushes = "if: github.event_name != 'push'";
    for (final step in [
      'Package unsigned Microsoft Store MSIX',
      'Upload Microsoft Store rehearsal package',
    ]) {
      expect(workflow, contains('- name: $step\n        $skipPushes'));
    }
    expect(
      workflow,
      contains('name: Windows Store MSIX bundle rehearsal\n    $skipPushes'),
    );
    expect(workflow, contains('needs: [android, windows, macos]'));
  });

  test('alpha builds require one approval and publish only test downloads', () {
    final workflow = read('.github/workflows/release.yml')
        .replaceAll('\r\n', '\n');

    String job(String name) => workflow
        .split('\n  $name:\n')[1]
        .split(RegExp(r'\n  [a-z_]+:\n'))
        .first;

    for (final name in ['windows', 'macos', 'ios', 'publish']) {
      expect(
        job(name),
        contains("if: needs.preflight.outputs.channel != 'alpha'"),
        reason: name,
      );
    }
    for (final name in ['winget', 'windows_store']) {
      expect(job(name), contains('needs: [preflight, windows]'), reason: name);
    }

    final windows = job('alpha_windows');
    expect(windows, contains("if: needs.preflight.outputs.channel == 'alpha'"));
    expect(windows, contains('arch: x64'));
    expect(windows, contains('arch: arm64'));
    expect(windows, contains('-alpha-unsigned'));
    expect(windows, isNot(contains('environment:')));
    expect(windows, isNot(contains('SIGNPATH')));

    final android = job('android');
    expect(android, contains('environment:'));
    expect(android, contains('name: alpha-android'));
    expect(android, contains('app-release.apk'));
    expect(android, contains('verify --verbose --print-certs'));

    final publisher = job('alpha_publish');
    expect(publisher, contains('needs: [preflight, android, alpha_windows]'));
    expect(
      publisher,
      contains("if: needs.preflight.outputs.channel == 'alpha'"),
    );
    expect(publisher, isNot(contains('environment:')));
    expect(publisher, contains('pattern: alpha-*'));
    expect(publisher, contains('--verify-tag --prerelease'));
    expect(publisher, contains('sha256sum'));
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

  test(
    'Microsoft Store packages use the reserved identity and both architectures',
    () {
      final manifest = read('windows/store/AppxManifest.xml.in');
      final packager = read('tool/release/package_windows_msix.ps1');
      final bundler = read('tool/release/bundle_windows_msix.ps1');

      expect(manifest, contains('Name="SindorinPtyLtd.orlintasks"'));
      expect(
        manifest,
        contains('Publisher="CN=07E61984-67E2-4A2A-9A9D-E32162EA87DA"'),
      );
      expect(manifest, contains('<PublisherDisplayName>Sindorin Pty Ltd'));
      expect(manifest, contains('Version="__STORE_VERSION__"'));
      expect(manifest, contains('ProcessorArchitecture="__ARCHITECTURE__"'));
      expect(manifest, contains('windows.toastNotificationActivation'));
      expect(manifest, contains('9c7f3e0a-55be-4db2-a67a-9e70bb4af76d'));
      expect(packager, contains("'x64', 'arm64'"));
      expect(packager, contains(r'$Version-windows-$Architecture-store.msix'));
      expect(bundler, contains('MakeAppx bundle failed'));

      for (final path in [
        '.github/workflows/package.yml',
        '.github/workflows/release.yml',
      ]) {
        final workflow = read(path);
        expect(workflow, contains('package_windows_msix.ps1'), reason: path);
        expect(workflow, contains('bundle_windows_msix.ps1'), reason: path);
      }
      expect(
        read('.github/workflows/release.yml'),
        contains('name: store-windows-msixbundle'),
      );
    },
  );

  test('release builds include required platform compatibility settings', () {
    final gradle = read('android/app/build.gradle.kts');
    final settings = read('android/settings.gradle.kts');
    final wrapper = read('android/gradle/wrapper/gradle-wrapper.properties');
    expect(gradle, contains('isCoreLibraryDesugaringEnabled = true'));
    expect(gradle, contains('coreLibraryDesugaring('));
    expect(gradle, contains('compileSdk = 37'));
    expect(settings, contains('version "9.3.1"'));
    expect(settings, contains('version "2.4.20"'));
    expect(wrapper, contains('gradle-9.5.0-all.zip'));

    final cmake = read('windows/CMakeLists.txt');
    expect(
      cmake,
      isNot(contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS')),
    );
  });

  test('Windows binary metadata is suitable for signing policy checks', () {
    final resources = read('windows/runner/Runner.rc');
    expect(resources, contains('VALUE "CompanyName", "Sindorin Pty Ltd"'));
    expect(resources, contains('VALUE "ProductName", "orlin tasks"'));
    expect(resources, contains('VALUE "FileDescription", "orlin tasks"'));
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

  test('bundled fonts retain and expose their OFL licences', () {
    const robotoLicense = 'assets/fonts/licenses/Roboto-OFL.txt';
    const robotoFlexLicense = 'assets/fonts/licenses/RobotoFlex-OFL.txt';
    final pubspec = read('pubspec.yaml');
    final main = read('lib/main.dart');

    expect(read(robotoLicense), startsWith('Copyright 2011'));
    expect(read(robotoFlexLicense), startsWith('Copyright 2017'));
    expect(read(robotoLicense), contains('SIL OPEN FONT LICENSE Version 1.1'));
    expect(
      read(robotoFlexLicense),
      contains('SIL OPEN FONT LICENSE Version 1.1'),
    );
    expect(pubspec, contains('- $robotoLicense'));
    expect(pubspec, contains('- $robotoFlexLicense'));
    expect(main, contains("'$robotoLicense'"));
    expect(main, contains("'$robotoFlexLicense'"));
    expect(main, contains("const ['Roboto']"));
    expect(main, contains("const ['Roboto Flex']"));
    expect(read('THIRD_PARTY_NOTICES.md'), contains('Roboto Flex'));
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
    expect(checklist, contains('9NLSV7L538R2'));
    expect(checklist, contains('macOS direct and Mac App Store'));
  });
}
