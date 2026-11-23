import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('clean validate scripts auto-use present local credential files', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();
    final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
        .readAsStringSync();

    expect(
      bashScript,
      contains('Using .env.credentials for local debug prefill.'),
    );
    expect(
      windowsScript,
      contains('Using .env.credentials for local debug prefill.'),
    );
    expect(bashScript, contains(r'--dart-define-from-file=${path}'));
    expect(windowsScript, contains(r'--dart-define-from-file=$path'));
  });

  test(
    'live CalDAV credential files are optional unless explicitly required',
    () {
      final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
          .readAsStringSync();
      final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
          .readAsStringSync();

      expect(
        bashScript,
        contains(r'if [[ "${live_caldav_tests}" == "true" ]]'),
      );
      expect(windowsScript, contains(r'if ($LiveCalDavTests)'));
      expect(bashScript, contains('export ORLIN_RUN_LIVE_CALDAV=true'));
      expect(windowsScript, contains(r'$env:ORLIN_RUN_LIVE_CALDAV = "true"'));
    },
  );

  test('live CalDAV tests run by default and can be switched off', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();
    final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
        .readAsStringSync();

    // The opt-out exists in both scripts...
    expect(bashScript, contains('--skip-live-caldav-tests)'));
    expect(windowsScript, contains(r'[switch]$SkipLiveCalDavTests'));
    // ...conflicts with the switch that requires them...
    expect(
      bashScript,
      contains(
        '--live-caldav-tests and --skip-live-caldav-tests cannot be used '
        'together.',
      ),
    );
    expect(
      windowsScript,
      contains(
        '-LiveCalDavTests and -SkipLiveCalDavTests cannot be used together.',
      ),
    );
    // ...and clears the variables so a value already set cannot sneak through.
    expect(
      bashScript,
      contains(
        'unset ORLIN_RUN_LIVE_CALDAV ORLIN_LIVE_CALDAV_CREDENTIALS_FILE',
      ),
    );
    expect(
      windowsScript,
      contains(
        r'[Environment]::SetEnvironmentVariable($name, $null, "Process")',
      ),
    );
    // PowerShell scopes the variables to the test run so they do not leak into
    // the terminal that started the script.
    expect(windowsScript, contains('Restore-LiveCalDavTestEnvironment'));
  });

  test('Windows app-data reset includes the current support directory', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();
    final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
        .readAsStringSync();

    expect(bashScript, contains(r'com.sindorin.orlin.tasks\orlin tasks'));
    expect(bashScript, contains('com.sindorin.orlin.tasks/orlin tasks'));
    expect(windowsScript, contains(r'com.sindorin.orlin.tasks\orlin tasks'));
  });

  test('upgrading the SDK and dependencies is an explicit opt-in', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();
    final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
        .readAsStringSync();

    expect(bashScript, contains('--upgrade)'));
    expect(windowsScript, contains(r'[switch]$Upgrade'));
    expect(bashScript, contains('run_flutter upgrade'));
    expect(bashScript, contains('run_flutter pub upgrade --major-versions'));
    expect(windowsScript, contains('flutter upgrade'));
    expect(windowsScript, contains('flutter pub upgrade --major-versions'));
    // Without the switch the scripts must keep resolving the committed lockfile.
    expect(bashScript, contains('run_flutter pub get'));
    expect(windowsScript, contains('flutter pub get'));
    expect(bashScript, contains(r'if [[ "${upgrade}" == "true" ]]'));
    expect(windowsScript, contains(r'if ($Upgrade)'));
  });

  test('upgrade only discards the SDK line-ending repair edits', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();
    final windowsScript = File('dev_scripts/windows/clean_validate_run.ps1')
        .readAsStringSync();

    for (final script in [bashScript, windowsScript]) {
      // --force is only added after the changes are proven to be repair edits.
      expect(script, contains('--ignore-cr-at-eol'));
      expect(script, contains('--force'));
      expect(script, contains('*.sh text eol=lf'));
    }
    expect(bashScript, contains('sdk_only_has_line_ending_repairs'));
    expect(windowsScript, contains('Test-SdkOnlyHasLineEndingRepairs'));
  });

  test('pubspec requires the SDK the committed lockfile was resolved with', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, contains('sdk: ^3.14.0'));
    expect(pubspec, contains('flutter: ">=3.50.0"'));
  });

  test('Bash clean validate script supports the macOS target', () {
    final bashScript = File('dev_scripts/bash/clean_validate_run.sh')
        .readAsStringSync();

    expect(bashScript, contains('windows | android | ios | macos'));
    expect(bashScript, contains('4 | macos'));
    expect(bashScript, contains('macos) reset_macos_app_data'));
    expect(bashScript, contains('default_platform="macos"'));
  });
}
