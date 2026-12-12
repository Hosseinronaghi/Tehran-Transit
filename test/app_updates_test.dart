import 'package:flutter_test/flutter_test.dart';
import 'package:tehran_transit/app_updates.dart';

void main() {
  test(
    'upgrade needs an increasing Android code and no version regression',
    () {
      expect(RahaAppUpdate.isUpgrade('0.6.3+11', '0.6.4+12'), isTrue);
      for (final version in ['0.7.0+11', '1.0.0+1', '0.6.4', '0.6.2+15']) {
        expect(RahaAppUpdate.isUpgrade('0.6.3+11', version), isFalse);
      }
    },
  );
  test('version comparison includes the Android build number', () {
    expect(RahaAppUpdate.compareVersions('0.6.10', '0.6.9'), greaterThan(0));
    expect(
      RahaAppUpdate.compareVersions('0.6.3+10', '0.6.3+9'),
      greaterThan(0),
    );
    expect(RahaAppUpdate.compareVersions('0.6.3+10', '0.6.3+10'), 0);
    expect(RahaAppUpdate.compareVersions('0.6.2+500', '0.6.3+1'), lessThan(0));
  });
}
