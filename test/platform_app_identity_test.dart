import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const appId = 'com.sindorin.orlin.tasks';
  const windowsAppUserModelId = 'Orlin.OrlinTasks';

  test('android keeps the production app id and launcher icons', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    expect(gradle, contains('namespace = "$appId"'));
    expect(gradle, contains('applicationId = "$appId"'));
    expect(gradle, isNot(contains('com.example')));

    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      final icon = File(
        'android/app/src/main/res/mipmap-$density/ic_launcher.png',
      );
      expect(icon.existsSync(), isTrue, reason: '$density icon is missing');
      expect(
        icon.lengthSync(),
        greaterThan(0),
        reason: '$density icon is empty',
      );
    }
  });

  test('iOS and Android show the lowercase product name', () {
    // DESIGN.md §branding: the product is "orlin tasks", always lowercase.
    // This is the name under the home-screen icon and in the system
    // notification-permission prompt.
    final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();

    expect(
      infoPlist,
      contains(
        '<key>CFBundleDisplayName</key>\n\t<string>orlin tasks</string>',
      ),
    );
    expect(
      infoPlist,
      contains('<key>CFBundleName</key>\n\t<string>orlin tasks</string>'),
    );
    expect(manifest, contains('android:label="orlin tasks"'));
  });

  test('ios keeps the production bundle id and app icon set', () {
    final project = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();

    expect(project, contains('PRODUCT_BUNDLE_IDENTIFIER = $appId;'));
    expect(project, isNot(contains('com.example')));

    const iconDir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    const iconFiles = [
      'Icon-App-20x20@1x.png',
      'Icon-App-20x20@2x.png',
      'Icon-App-20x20@3x.png',
      'Icon-App-29x29@1x.png',
      'Icon-App-29x29@2x.png',
      'Icon-App-29x29@3x.png',
      'Icon-App-40x40@1x.png',
      'Icon-App-40x40@2x.png',
      'Icon-App-40x40@3x.png',
      'Icon-App-60x60@2x.png',
      'Icon-App-60x60@3x.png',
      'Icon-App-76x76@1x.png',
      'Icon-App-76x76@2x.png',
      'Icon-App-83.5x83.5@2x.png',
      'Icon-App-1024x1024@1x.png',
    ];

    for (final fileName in iconFiles) {
      final icon = File('$iconDir/$fileName');
      expect(icon.existsSync(), isTrue, reason: '$fileName is missing');
      expect(icon.lengthSync(), greaterThan(0), reason: '$fileName is empty');
    }
  });

  test('macOS keeps the production bundle id, entitlements and icons', () {
    final appInfo = File('macos/Runner/Configs/AppInfo.xcconfig')
        .readAsStringSync();
    final debugEntitlements = File('macos/Runner/DebugProfile.entitlements')
        .readAsStringSync();
    final releaseEntitlements = File('macos/Runner/Release.entitlements')
        .readAsStringSync();

    expect(appInfo, contains('PRODUCT_BUNDLE_IDENTIFIER = $appId'));
    expect(appInfo, contains('PRODUCT_NAME = orlin tasks'));
    expect(appInfo, isNot(contains('com.example')));

    for (final entitlements in [debugEntitlements, releaseEntitlements]) {
      expect(entitlements, contains('com.apple.security.app-sandbox'));
      expect(entitlements, contains('com.apple.security.network.client'));
      expect(entitlements, contains('keychain-access-groups'));
      expect(
        entitlements,
        isNot(contains('com.apple.security.network.server')),
      );
    }

    const iconDir = 'macos/Runner/Assets.xcassets/AppIcon.appiconset';
    for (final size in [16, 32, 64, 128, 256, 512, 1024]) {
      final icon = File('$iconDir/app_icon_$size.png');
      expect(icon.existsSync(), isTrue, reason: '$size px icon is missing');
      expect(
        icon.lengthSync(),
        greaterThan(0),
        reason: '$size px icon is empty',
      );
    }
  });

  test('windows keeps production publisher title and icon metadata', () {
    final runnerRc = File('windows/runner/Runner.rc').readAsStringSync();
    final runnerCmake = File('windows/runner/CMakeLists.txt')
        .readAsStringSync();
    final runnerMain = File('windows/runner/main.cpp').readAsStringSync();
    final runnerUtils = File('windows/runner/utils.cpp').readAsStringSync();
    final notificationGateway = File(
      'lib/infrastructure/notifications/flutter_local_task_notification_gateway.dart',
    ).readAsStringSync();

    expect(runnerRc, contains('VALUE "CompanyName", "Sindorin Pty Ltd"'));
    expect(runnerRc, contains('VALUE "InternalName", "OrlinTasks"'));
    expect(runnerRc, contains('VALUE "FileDescription", "orlin tasks"'));
    expect(runnerRc, contains('VALUE "ProductName", "orlin tasks"'));
    expect(
      runnerRc,
      contains(
        'IDI_APP_ICON            ICON                    '
        '"resources\\\\app_icon.ico"',
      ),
    );
    expect(runnerRc, isNot(contains('com.example')));

    final icon = File('windows/runner/resources/app_icon.ico');
    expect(icon.existsSync(), isTrue);
    expect(icon.lengthSync(), greaterThan(0));

    expect(
      notificationGateway,
      contains(
        "static const windowsAppUserModelId = '$windowsAppUserModelId';",
      ),
    );
    expect(notificationGateway, contains('app_icon.ico'));
    expect(
      notificationGateway,
      contains('WindowsImagePlacement.appLogoOverride'),
    );
    expect(notificationGateway, contains('assets/branding/orlin-icon.png'));
    expect(runnerCmake, contains('resources/app_icon.ico'));
    expect(runnerCmake, contains('app_icon.ico'));
    expect(runnerMain, contains('EnsureWindowsAppIdentity();'));
    expect(
      runnerUtils,
      contains(
        'constexpr wchar_t kAppUserModelId[] = L"$windowsAppUserModelId";',
      ),
    );
    expect(
      runnerUtils,
      contains('SetCurrentProcessExplicitAppUserModelID(kAppUserModelId)'),
    );
    expect(runnerUtils, contains('PKEY_AppUserModel_ID'));
    expect(runnerUtils, contains('PKEY_AppUserModel_ToastActivatorCLSID'));
  });

  test('windows Store manifest keeps Partner Center identity', () {
    final manifest = File('windows/store/AppxManifest.xml.in')
        .readAsStringSync();

    expect(manifest, contains('Name="SindorinPtyLtd.orlintasks"'));
    expect(
      manifest,
      contains('Publisher="CN=07E61984-67E2-4A2A-9A9D-E32162EA87DA"'),
    );
    expect(manifest, contains('<PublisherDisplayName>Sindorin Pty Ltd'));
    expect(manifest, contains('Executable="orlin_tasks.exe"'));
    expect(manifest, contains('Id="OrlinTasks"'));
    // DisplayName must equal the name reserved in Partner Center, which is
    // lowercase ("orlin tasks"), or Store ingestion rejects the package.
    expect(manifest, contains('<DisplayName>orlin tasks</DisplayName>'));
    expect(manifest, contains('DisplayName="orlin tasks"'));
    expect(manifest, isNot(contains('Orlin Tasks')));
  });
}
