import 'dart:math' as math;

/// One station on a train's line, in order, as Rail Mate's server gives it
/// from RailCore's timetable (GET /api/rail?kind=platforms): a halt, or a
/// station the train runs through, with its booked time there.
class LinePoint {
  const LinePoint({required this.code, this.name, this.km, this.bookedAbs, this.stops = false});

  final String code;

  /// RailCore's name; null at halts, which the app names itself.
  final String? name;

  /// Distance from the first station.
  final double? km;

  /// The booked time it runs through, as minutes from midnight of the run's
  /// first day, like [Stop.arrAbs]; null when the timetable has none.
  final int? bookedAbs;

  /// Whether the train halts here.
  final bool stops;
}

/// "HH:mm" on day [day] of a run, as minutes from midnight of its first day.
int? minutesOfRun(int? day, String? hm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(hm ?? '');
  if (m == null || day == null) return null;
  return (day - 1) * 1440 + int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

/// The line in the server's answer; null when it has no station the train
/// runs through.
List<LinePoint>? lineFromJson(Map<String, dynamic> j) {
  double? km(Object? v) => v is num ? v.toDouble() : null;
  int? whole(Object? v) => v is num ? v.round() : null;
  final line = <LinePoint>[
    for (final x in (j['line'] is List ? j['line'] as List : const []))
      if (x is Map && x['code'] is String && (x['code'] as String).isNotEmpty)
        x['stops'] == true
            ? LinePoint(code: (x['code'] as String).toUpperCase(), km: km(x['km']), stops: true)
            : LinePoint(
                code: (x['code'] as String).toUpperCase(),
                name: x['name'] is String ? x['name'] as String : null,
                km: km(x['km']),
                bookedAbs: minutesOfRun(whole(x['day']), x['at'] is String ? x['at'] as String : null),
              ),
  ];
  return line.any((p) => !p.stops) ? line : null;
}

/// The stations [line] runs through between halts [from] and [to], in order.
/// Null when the line does not have both halts in that order: the app's own
/// list is used then.
List<LinePoint>? throughLine(List<LinePoint>? line, String from, String to) {
  if (line == null) return null;
  final a = line.indexWhere((p) => p.stops && p.code == from);
  if (a < 0) return null;
  final b = line.indexWhere((p) => p.stops && p.code == to, a + 1);
  if (b < 0) return null;
  return [for (final p in line.sublist(a + 1, b)) if (!p.stops) p];
}

/// How far a train at [km] is through each of [points] (sorted by km) between
/// halts at [fromKm] and [toKm]: 0.5 is at the station, 1 well past it; and
/// which point the train marker belongs with (null when not among them).
({List<double> parts, int? marker}) throughProgress(List<LinePoint> points, double fromKm, double toKm, double km) {
  final ks = [for (final p in points) p.km];
  final parts = <double>[
    for (var i = 0; i < ks.length; i++)
      () {
        final k = ks[i];
        if (k == null) return 0.0;
        final before = (i > 0 ? ks[i - 1] : null) ?? fromKm;
        final after = (i + 1 < ks.length ? ks[i + 1] : null) ?? toKm;
        if (km >= k) return after > k ? .5 + .5 * math.min(1, (km - k) / (after - k)) : 1.0;
        return k > before ? .5 - .5 * math.min(1, (k - km) / (k - before)) : 0.0;
      }(),
  ];
  int? marker;
  if (km > fromKm && km < toKm) {
    var best = double.infinity;
    for (var i = 0; i < ks.length; i++) {
      final k = ks[i];
      if (k != null && (km - k).abs() < best) {
        best = (km - k).abs();
        marker = i;
      }
    }
  }
  return (parts: parts, marker: marker);
}
