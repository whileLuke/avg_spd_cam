import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/route_service.dart';

class HomePage extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final svc = Provider.of<RouteService>(context);
    return Scaffold(
      appBar: AppBar(title: Text('Avg-Speed Camera Tracker')),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(children: [
          // Destination inputs and speed limit
          Row(children: [
            Expanded(child: TextField(
              decoration: InputDecoration(hintText: 'Dest lat', hintStyle: TextStyle(color: Colors.white54)),
              keyboardType: TextInputType.numberWithOptions(decimal: true),
              onChanged: (v){ svc.destLat = double.tryParse(v); },
            )),
            SizedBox(width: 8),
            Expanded(child: TextField(
              decoration: InputDecoration(hintText: 'Dest lon', hintStyle: TextStyle(color: Colors.white54)),
              keyboardType: TextInputType.numberWithOptions(decimal: true),
              onChanged: (v){ svc.destLon = double.tryParse(v); },
            )),
          ]),
          SizedBox(height:8),
          TextField(
            decoration: InputDecoration(hintText: 'Speed limit (km/h)', hintStyle: TextStyle(color: Colors.white54)),
            keyboardType: TextInputType.number,
            onChanged: (v){ svc.speedLimit = int.tryParse(v ?? '0'); },
          ),
          SizedBox(height:8),
          Row(children:[
            ElevatedButton(onPressed: svc.setStartFromDevice, child: Text('Use my location')),
            SizedBox(width:8),
            ElevatedButton(onPressed: svc.startTracking, child: Text('Start')),
            SizedBox(width:8),
            ElevatedButton(onPressed: svc.stopTracking, child: Text('Stop')),
          ]),
          SizedBox(height:12),
          // Readouts
          _buildReadout('Current Speed', svc.currentSpeedKmh?.toStringAsFixed(1) ?? '--'),
          _buildReadout('Average So Far', svc.avgSoFarKmh?.toStringAsFixed(1) ?? '--'),
          _buildReadout('Required Avg', svc.requiredAvgKmh?.toStringAsFixed(1) ?? '--'),
          _buildReadout('Distance Travelled', svc.traveledKm?.toStringAsFixed(3) ?? '--'),
          _buildReadout('Distance Remaining', svc.remainingKm?.toStringAsFixed(3) ?? '--'),
          Spacer(),
          Text(svc.status, style: TextStyle(color: Colors.white54))
        ]),
      ),
    );
  }

  Widget _buildReadout(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical:6.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label, style: TextStyle(color: Colors.white70)), Text(value, style: TextStyle(fontSize:18, fontWeight: FontWeight.bold))],
      ),
    );
  }
}
