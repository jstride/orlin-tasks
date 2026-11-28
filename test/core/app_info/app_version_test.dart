import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/app_info/app_version.dart';

void main() {
  group('formatAppVersion', () {
    test('joins name and build the way pubspec.yaml writes them', () {
      expect(formatAppVersion(version: '0.3.0', buildNumber: '42'), '0.3.0+42');
    });

    test('omits an empty build number', () {
      expect(formatAppVersion(version: '1.0.0', buildNumber: ''), '1.0.0');
    });

    test('trims platform whitespace', () {
      expect(
        formatAppVersion(version: ' 1.2.3 ', buildNumber: ' 7 '),
        '1.2.3+7',
      );
    });

    test('reports no version when the platform gave no name', () {
      expect(formatAppVersion(version: '', buildNumber: '5'), isNull);
    });
  });
}
