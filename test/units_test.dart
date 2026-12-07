import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/format.dart';

void main() {
  tearDown(() => useMiles = false);

  test('km/h and km by default', () {
    expect(formatSpeed(20), '72.0');
    expect(formatDistance(12345), '12.3');
    expect(speedUnit, 'km/h');
    expect(distanceUnit, 'km');
    expect(speedScaleLabels.top, '80+');
  });

  test('mph and miles when chosen; heights stay in metres', () {
    useMiles = true;
    expect(formatSpeed(20), '44.7');
    expect(formatDistance(1609.344), '1.0');
    expect(formatDistance(200000), '124');
    expect(speedUnit, 'mph');
    expect(distanceUnit, 'mi');
    expect(speedUnitSpoken, 'miles per hour');
    expect(speedScaleLabels, (mid: '25', top: '50+'));
    expect(formatMetres(3120), '3,120');
    // The diagnostics report stays metric whatever the screen shows.
    expect(formatKmh(20), '72.0');
    expect(formatKm(12345), '12.3');
  });
}
