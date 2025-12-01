import 'dart:math';
import 'package:latlong2/latlong.dart';

final Distance _dist = Distance();

// Haversine meters between two lat/lon
double haversineMeters(double lat1, double lon1, double lat2, double lon2){
  return _dist.as(LengthUnit.Meter, LatLng(lat1,lon1), LatLng(lat2,lon2));
}

// decode polyline (encoded polyline) to list of LatLng
List<LatLng> decodePolylineToLatLngList(String encoded) {
  var index = 0;
  var lat = 0;
  var lng = 0;
  final List<LatLng> path = [];
  while (index < encoded.length) {
    int b, shift = 0, result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    int dlat = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lat += dlat;

    shift = 0;
    result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    int dlng = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lng += dlng;

    path.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return path;
}

// project position onto polyline and compute remaining meters from projected point to end
class ProjectionResult {
  final double alongMeters;
  final double lateralMeters;
  final int index;
  ProjectionResult({required this.alongMeters, required this.lateralMeters, required this.index});
}

ProjectionResult remainingAlongPolyline(List<LatLng> poly, LatLng pos){
  if (poly.length == 0) return ProjectionResult(alongMeters: 0, lateralMeters: double.infinity, index: 0);
  // precompute cumulative distances
  final cum = <double>[0.0];
  for (var i=1;i<poly.length;i++){
    final seg = haversineMeters(poly[i-1].latitude, poly[i-1].longitude, poly[i].latitude, poly[i].longitude);
    cum.add(cum.last + seg);
  }
  double bestDist = double.infinity;
  int bestI = 0;
  double bestAlong = 0.0;
  for (var i=0;i<poly.length-1;i++){
    final p = poly[i], q = poly[i+1];
    // vector projection in lon/lat space (approx OK for small segments)
    final x1 = p.longitude, y1 = p.latitude;
    final x2 = q.longitude, y2 = q.latitude;
    final x0 = pos.longitude, y0 = pos.latitude;
    final dx = x2 - x1, dy = y2 - y1;
    final denom = dx*dx + dy*dy;
    double t = 0.0;
    if (denom != 0.0) t = ((x0 - x1)*dx + (y0 - y1)*dy)/denom;
    if (t < 0) t = 0.0;
    if (t > 1) t = 1.0;
    final projLat = y1 + t*dy;
    final projLon = x1 + t*dx;
    final latlonDist = haversineMeters(projLat, projLon, pos.latitude, pos.longitude);
    final segmentLen = haversineMeters(p.latitude, p.longitude, q.latitude, q.longitude);
    final alongMeters = cum.last - (cum[i] + t * segmentLen);
    if (latlonDist < bestDist) {
      bestDist = latlonDist;
      bestI = i;
      bestAlong = alongMeters;
    }
  }
  return ProjectionResult(alongMeters: bestAlong, lateralMeters: bestDist, index: bestI);
}
