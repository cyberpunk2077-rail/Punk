import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import '../data/rail_repository.dart';
import '../models/models.dart';
import 'live_estimator.dart';

/// Result of snapping the phone's GPS fix onto a train's route.
class GpsFix {
  final double lat, lng;

  /// Stop index the user has most recently passed.
  final int segmentIndex;

  /// Fraction along the segment towards the next stop.
  final double fraction;

  /// Distance from origin along the route, km.
  final double km;

  /// Straight-line distance from the route line, km. Large values mean the
  /// user is probably not on this train.
  final double offRouteKm;

  /// Estimated delay in minutes (positive = late).
  final int delay;

  const GpsFix(this.lat, this.lng, this.segmentIndex, this.fraction, this.km,
      this.offRouteKm, this.delay);
}

class GpsLocator {
  /// Asks for permission and returns the current position.
  static Future<Position> currentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw 'loc_off'; // translation key
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      throw 'loc_denied'; // translation key
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }

  /// Snaps [lat]/[lng] onto [train]'s route (straight lines between stations)
  /// and works out delay against the timetable for [journeyDate].
  static GpsFix? locate(RailRepository repo, Train train, DateTime journeyDate,
      double lat, double lng, DateTime now) {
    GpsFix? best;
    // Only stops whose station has coordinates can anchor the route line.
    final anchors = <(int, Station)>[
      for (var i = 0; i < train.stops.length; i++)
        if (repo.station(train.stops[i].code) case final st? when st.hasLocation) (i, st),
    ];
    for (var k = 0; k < anchors.length - 1; k++) {
      final (ia, a) = anchors[k];
      final (ib, b) = anchors[k + 1];
      // Project onto the segment in a local flat (equirectangular) frame.
      final kx = 111.32 * math.cos(lat * math.pi / 180), ky = 110.57;
      final ax = (a.lng! - lng) * kx, ay = (a.lat! - lat) * ky;
      final bx = (b.lng! - lng) * kx, by = (b.lat! - lat) * ky;
      final dx = bx - ax, dy = by - ay;
      final len2 = dx * dx + dy * dy;
      final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
      final px = ax + t * dx, py = ay + t * dy;
      final off = math.sqrt(px * px + py * py);
      if (best == null || off < best.offRouteKm) {
        final km = train.stops[ia].km + t * (train.stops[ib].km - train.stops[ia].km);
        // Segment = last real stop passed at this distance.
        var seg = ia;
        while (seg + 1 < ib && train.stops[seg + 1].km <= km) {
          seg++;
        }
        final start = DateTime(journeyDate.year, journeyDate.month, journeyDate.day);
        final nowMin = now.difference(start).inSeconds / 60.0;
        final delay = (nowMin - LiveEstimator.scheduledMinuteAtKm(train, km)).round();
        best = GpsFix(lat, lng, seg, t, km, off, delay);
      }
    }
    return best;
  }
}
