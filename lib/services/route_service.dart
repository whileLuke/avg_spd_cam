import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart';
import 'package:latlong2/latlong.dart';

import '../utils/geometry.dart'; // polyline decode + projection + haversine helpers

class RouteService extends ChangeNotifier {
  // config
  static const MAX_ACCEPTABLE_ACCURACY = 50.0; // meters
  static const MIN_MOVE_THRESHOLD = 3.0; // meters
  static const OSRM_URL = 'https://router.project-osrm.org';

  // state
  Database? _db;
  double? destLat, destLon;
  int? speedLimit;
  LatLng? _start;
  Position? _lastPos;
  StreamSubscription<Position>? _posSub;

  // metrics
  double traveledMeters = 0.0;
  double? remainingMeters;
  double? currentSpeedKmh;
  double? avgSoFarKmh;
  double? requiredAvgKmh;
  String status = 'idle';

  // cached route
  String? _routeKey;
  List<LatLng>? _routePoly; // decoded polyline points
  double? _routeDistanceMeters;
  int? _routeFetchedAt;

  // recorded fixes (for CSV)
  final List<Map<String,dynamic>> _fixes = [];

  // init and DB
  Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    final dbPath = join(docs.path, 'route_cache.db');
    _db = await openDatabase(dbPath, version: 1,
      onCreate: (db, v) async {
        await db.execute('CREATE TABLE route_cache(key TEXT PRIMARY KEY, poly TEXT, distance_m REAL, fetched_at INTEGER)');
      });
  }

  // setters
  set speedLimit(int? v) { speedLimit = v; notifyListeners(); }
  set destLat(double? v) { destLat = v; notifyListeners(); }
  set destLon(double? v) { destLon = v; notifyListeners(); }

  // set start from device once
  Future<void> setStartFromDevice() async {
    final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
    _start = LatLng(pos.latitude, pos.longitude);
    _routeKey = _makeRouteKey(_start!, _destSafe());
    status = 'start set from device';
    notifyListeners();
  }

  LatLng _destSafe() => LatLng(destLat ?? 0.0, destLon ?? 0.0);

  String _makeRouteKey(LatLng s, LatLng d) => '${s.latitude.toStringAsFixed(6)},${s.longitude.toStringAsFixed(6)}->${d.latitude.toStringAsFixed(6)},${d.longitude.toStringAsFixed(6)}';

  // start tracking
  Future<void> startTracking() async {
    if (_start == null) {
      // set start from device automatically if not set
      await setStartFromDevice();
      if (_start == null) { status='no start'; notifyListeners(); return; }
    }
    if (destLat == null || destLon == null) {
      status='set destination';
      notifyListeners();
      return;
    }
    _routeKey ??= _makeRouteKey(_start!, _destSafe());
    await _loadCachedRoute();
    _posSub?.cancel();
    _posSub = Geolocator.getPositionStream(
      desiredAccuracy: LocationAccuracy.best,
      distanceFilter: 1,
      intervalDuration: Duration(seconds:1)
    ).listen(_onPosition, onError: (e){ status='gps error'; notifyListeners();});
    status = 'tracking';
    notifyListeners();
    // try OSRM fetch once
    _fetchAndCacheRoute();
  }

  Future<void> stopTracking() async {
    await _posSub?.cancel();
    _posSub = null;
    status = 'stopped';
    notifyListeners();
  }

  Future<void> _onPosition(Position p) async {
    if (p.accuracy > MAX_ACCEPTABLE_ACCURACY) {
      status = 'poor accuracy ${p.accuracy}m';
      notifyListeners();
      return;
    }
    if (_lastPos == null) _lastPos = p;

    final seg = haversineMeters(_lastPos!.latitude, _lastPos!.longitude, p.latitude, p.longitude);
    if (seg >= MIN_MOVE_THRESHOLD) {
      traveledMeters += seg;
    }
    // speed - prefer device speed if present, else derive
    double speedMs = (p.speed != null && p.speed! >= 0.2) ? p.speed! : (seg / ((p.timestamp!.millisecondsSinceEpoch - _lastPos!.timestamp!.millisecondsSinceEpoch) / 1000.0));
    currentSpeedKmh = speedMs * 3.6;

    // time elapsed in hours
    final elapsedHours = (p.timestamp!.difference(_fixes.isNotEmpty ? DateTime.parse(_fixes.first['t']) : p.timestamp!).inMilliseconds) / 3600000.0;
    if (elapsedHours > 0 && traveledMeters > 0) {
      avgSoFarKmh = (traveledMeters / 1000.0) / elapsedHours;
    } else { avgSoFarKmh = null; }

    // remaining meters: prefer cached polyline projection
    if (_routePoly != null && _routePoly!.isNotEmpty) {
      final proj = remainingAlongPolyline(_routePoly!, LatLng(p.latitude, p.longitude));
      remainingMeters = proj.alongMeters;
    } else if (_routeDistanceMeters != null) {
      // fallback - naive: straight-line
      remainingMeters = haversineMeters(p.latitude, p.longitude, destLat!, destLon!);
    } else {
      remainingMeters = haversineMeters(p.latitude, p.longitude, destLat!, destLon!);
    }

    // compute required average
    requiredAvgKmh = _computeRequiredAvgKmH(traveledMeters/1000.0, (remainingMeters ?? 0)/1000.0, avgSoFarKmh ?? 0.0, (speedLimit ?? 0).toDouble());

    // record fix for CSV
    _fixes.add({
      't': p.timestamp!.toIso8601String(),
      'lat': p.latitude,
      'lon': p.longitude,
      'accuracy': p.accuracy,
      'speed': p.speed
    });

    _lastPos = p;
    status = 'tracking — ${(_fixes.length)} fixes';
    notifyListeners();

    // refresh OSRM periodically if online (non-blocking)
    final now = DateTime.now().millisecondsSinceEpoch;
    if ((_routeFetchedAt == null) || (now - (_routeFetchedAt ?? 0) > 15000)) {
      _fetchAndCacheRoute();
    }
  }

  double? get traveledKm => traveledMeters/1000.0;
  double? get remainingKm => remainingMeters == null ? null : remainingMeters! / 1000.0;

  // CSV export
  Future<String> exportCsv() async {
    final sb = StringBuffer();
    sb.writeln('timestamp,lat,lon,accuracy_m,speed_m_s');
    for (final r in _fixes) {
      sb.writeln('${r['t']},${r['lat']},${r['lon']},${r['accuracy']},${r['speed']}');
    }
    return sb.toString();
  }

  // compute required average with clamping to speed limit
  double? _computeRequiredAvgKmH(double traveledKm, double remainingKm, double avgSoFarKmh, double speedLimitKmh) {
    if (remainingKm <= 1e-6) return 0.0;
    if (speedLimitKmh <= 0.0) return null;
    final totalKm = traveledKm + remainingKm;
    final numerator = (speedLimitKmh * totalKm) - (avgSoFarKmh * traveledKm);
    if (numerator <= 0) return 0.0;
    var req = numerator / remainingKm;
    if (req > speedLimitKmh) req = speedLimitKmh; // never recommend above limit
    if (req < 0) req = 0.0;
    return req;
  }

  // OSRM fetch + cache
  Future<void> _fetchAndCacheRoute() async {
    if (_db == null) return;
    if (_routeKey == null) return;
    try {
      final origin = _lastPos != null ? '${_lastPos!.longitude},${_lastPos!.latitude}' : '${_start!.longitude},${_start!.latitude}';
      final dest = '${this.destLon},${this.destLat}';
      final url = '${RouteService.OSRM_URL}/route/v1/driving/$origin;$dest?overview=full&geometries=polyline';
      final r = await http.get(Uri.parse(url));
      if (r.statusCode == 200) {
        final body = jsonDecode(r.body);
        if (body['routes'] != null && body['routes'].isNotEmpty) {
          final route = body['routes'][0];
          final dist = (route['distance'] as num).toDouble();
          final geom = route['geometry'] as String;
          // decode polyline
          final poly = decodePolylineToLatLngList(geom);
          _routeDistanceMeters = dist;
          _routePoly = poly;
          _routeFetchedAt = DateTime.now().millisecondsSinceEpoch;
          // store in DB (upsert)
          final polyJson = jsonEncode(poly.map((p)=>{'lat':p.latitude,'lon':p.longitude}).toList());
          await _db!.insert('route_cache', {'key': _routeKey, 'poly': polyJson, 'distance_m': dist, 'fetched_at': _routeFetchedAt}, conflictAlgorithm: ConflictAlgorithm.replace);
          status = 'route cached (${(dist/1000.0).toStringAsFixed(2)} km)';
          notifyListeners();
        }
      } else {
        status = 'OSRM fetch failed ${r.statusCode}';
        notifyListeners();
      }
    } catch (e) {
      status = 'OSRM error: ${e.toString()}';
      notifyListeners();
    }
  }

  Future<void> _loadCachedRoute() async {
    if (_db == null) return;
    if (_routeKey == null) return;
    final rows = await _db!.query('route_cache', where: 'key = ?', whereArgs: [_routeKey]);
    if (rows.isNotEmpty) {
      final row = rows.first;
      final polyJson = row['poly'] as String;
      final List parsed = jsonDecode(polyJson);
      _routePoly = parsed.map((m) => LatLng((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble())).toList();
      _routeDistanceMeters = (row['distance_m'] as num).toDouble();
      _routeFetchedAt = (row['fetched_at'] as num).toInt();
      status = 'loaded cached route';
      notifyListeners();
    }
  }
}
