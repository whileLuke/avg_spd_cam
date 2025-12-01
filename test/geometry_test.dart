import 'package:flutter_test/flutter_test.dart';
import 'package:avg_speed_tracker/utils/geometry.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('haversine simple', () {
    final m = haversineMeters(-33.865143, 151.209900, -33.865, 151.21);
    expect(m, greaterThan(0));
  });

  test('polyline projection basic', () {
    // straight line poly from A to B
    final poly = [LatLng(0.0,0.0), LatLng(0.0,0.1), LatLng(0.0,0.2)];
    final pos = LatLng(0.0001, 0.05);
    final res = remainingAlongPolyline(poly, pos);
    expect(res.alongMeters, greaterThan(0));
    expect(res.lateralMeters, lessThan(1000)); // small lateral
  });
}
