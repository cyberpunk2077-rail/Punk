import 'dart:math' as math;

import '../data/rail_repository.dart';
import '../models/models.dart';

/// One station on a train's line: a halt, or a station it runs through.
class RoutePoint {
  const RoutePoint({required this.code, required this.km, required this.stops, this.name});
  final String code;

  /// The station's name when the app's own data may not know it.
  final String? name;

  /// Distance from the first station. Exact at halts (the timetable's);
  /// worked out from the station's position for the stations in between.
  final double km;

  /// Whether the train halts here.
  final bool stops;
}

/// Where the train is among the stations on its line.
class RouteNearby {
  const RouteNearby({this.last, this.next, this.nextStop, required this.km});

  /// The last station passed, halt or not.
  final RoutePoint? last;

  /// The next station on the line, halt or not.
  final RoutePoint? next;

  /// The next station the train halts at.
  final RoutePoint? nextStop;

  /// The train's distance from the first station.
  final double km;

  double? get sinceLast => last == null ? null : km - last!.km;
  double? get toNext => next == null ? null : next!.km - km;
  double? get toNextStop => nextStop == null ? null : nextStop!.km - km;
}

final _cache = <String, List<RoutePoint>>{};

/// Every station on [train]'s line in order, with its distance from the first.
List<RoutePoint> routePoints(Train train, RailRepository repo) => _cache.putIfAbsent(train.number, () {
      final out = <RoutePoint>[];
      final s = train.stops;
      for (var i = 0; i < s.length; i++) {
        out.add(RoutePoint(code: s[i].code, km: s[i].km.toDouble(), stops: true));
        if (i == s.length - 1) break;
        final through = repo.passingBetween(s[i].code, s[i + 1].code);
        if (through.isEmpty) continue;
        final a = repo.station(s[i].code), b = repo.station(s[i + 1].code);
        final from = s[i].km.toDouble(), span = (s[i + 1].km - s[i].km).toDouble();
        var prev = from;
        for (final (k, p) in through.indexed) {
          // Share of the way from A to B: by position when every station has
          // one, else evenly spaced.
          var part = (k + 1) / (through.length + 1);
          final at = repo.station(p.code);
          if (a != null && b != null && at != null && a.hasLocation && b.hasLocation && at.hasLocation) {
            final da = _km(a, at), db = _km(at, b);
            if (da + db > 0) part = da / (da + db);
          }
          // Keep the order: each station after the one before it.
          final km = math.max(prev, from + span * part).clamp(from, from + span).toDouble();
          out.add(RoutePoint(code: p.code, km: km, stops: false));
          prev = km;
        }
      }
      return out;
    });

/// A station's name to show: the app's (in its language) when it knows the
/// station, else the live run's; capitals turned into Title Case, as small
/// stations' names often come in capitals.
String routePointName(RailRepository repo, RoutePoint p) {
  final s = repo.station(p.code) != null ? repo.stationName(p.code) : p.name ?? p.code;
  return RegExp('[a-z]').hasMatch(s)
      ? s
      : s.toLowerCase().replaceAllMapped(RegExp(r'(^|\s)\S'), (m) => m[0]!.toUpperCase());
}

/// Distance to show: "<1" close by, else "~12".
String kmText(double km) => km < 1 ? '<1' : '~${km.round()}';

/// The stations around a train that is [km] from its first station.
RouteNearby nearbyOnRoute(List<RoutePoint> points, double km) {
  RoutePoint? last, next, nextStop;
  for (final p in points) {
    if (p.km <= km) {
      last = p;
    } else {
      next ??= p;
      if (p.stops) {
        nextStop = p;
        break;
      }
    }
  }
  return RouteNearby(last: last, next: next, nextStop: nextStop, km: km);
}

double _km(Station a, Station b) {
  const r = 6371.0;
  final dLat = (b.lat! - a.lat!) * math.pi / 180, dLng = (b.lng! - a.lng!) * math.pi / 180;
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(a.lat! * math.pi / 180) * math.cos(b.lat! * math.pi / 180) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}
