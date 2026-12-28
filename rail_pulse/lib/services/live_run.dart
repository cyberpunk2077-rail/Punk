import 'dart:math' as math;

import '../models/models.dart';
import 'train_line.dart';

/// One run of a train, as Rail Mate's server gives it: from RailCore, or from
/// irctc.dev when RailCore cannot answer (GET /api/rail?kind=train).
///
/// Its stops are the halts, named in English ("Itarsi Jn"); RailCore's also
/// carry the station code. For stops passed, `arrives`/`departs` are the
/// actual times; for stops ahead, the expected ones. The current place may be
/// a station the train does not stop at ("Barbatpur"). RailCore's runs also
/// have a [position]: exactly where the train is on the line.
class TrainRun {
  const TrainRun({
    required this.trainNumber,
    this.currentLocation,
    this.locationStatus,
    this.delay,
    this.lastUpdated,
    required this.stops,
    this.position,
    this.passing = const {},
  });

  final String trainNumber;
  final String? currentLocation, locationStatus, lastUpdated;

  /// Minutes late now (negative: early); null before the start.
  final int? delay;
  final List<RunStop> stops;

  /// Where the train is on the line, while it is on its way (RailCore only).
  final RunPosition? position;

  /// The stations it runs through without stopping, by code (RailCore only).
  final Map<String, RunPass> passing;

  factory TrainRun.fromJson(Map<String, dynamic> j) {
    final list = j['stops'] is List ? j['stops'] as List : const [];
    return TrainRun(
      trainNumber: _text(j['trainNumber']) ?? '',
      currentLocation: _text(j['currentLocation']),
      locationStatus: _text(j['locationStatus'])?.toLowerCase(),
      delay: _int(j['currentDelayMin']),
      lastUpdated: _text(j['lastUpdated']),
      stops: [for (final s in list) if (s is Map<String, dynamic>) RunStop.fromJson(s)],
      position: j['position'] is Map<String, dynamic> ? RunPosition.fromJson(j['position']) : null,
      passing: {
        for (final x in (j['passing'] is List ? j['passing'] as List : const []))
          if (x is Map && _text(x['code']) != null)
            _text(x['code'])!.toUpperCase(): RunPass(
              abs: minutesOfRun(_int(x['day']), _text(x['at'])),
              delay: _int(x['delayMin']),
              passed: x['passed'] == true,
            ),
      },
    );
  }

  bool get notStarted {
    final s = locationStatus ?? '';
    return s.contains('yet') || s.contains('not started') || stops.every((x) => x.state == RunState.upcoming);
  }

  bool get finished {
    final s = locationStatus ?? '';
    return s.contains('reached') || s.contains('destination') || s.contains('terminated') || s.contains('completed') ||
        (stops.isNotEmpty && stops.every((x) => x.state == RunState.passed));
  }

  /// Standing at [currentLocation] rather than having left it.
  bool get standing {
    final s = locationStatus ?? '';
    return !s.contains('depart') && (s.contains('arriv') || s.startsWith('at') || s.contains(' at'));
  }

  /// "11:25" when the update is from [today] (as "22 Dec"), else "21 Dec 23:40".
  String? updatedText(DateTime today) {
    final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})[A-Za-z]*\s+\d{4}\s+(\d{1,2}:\d{2})').firstMatch(lastUpdated ?? '');
    if (m == null) return lastUpdated;
    const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
    final sameDay = int.parse(m[1]!) == today.day && months.indexOf(m[2]!.toLowerCase()) + 1 == today.month;
    return sameDay ? m[3] : '${m[1]} ${m[2]} ${m[3]}';
  }
}

enum RunState { passed, current, upcoming }

/// A run at a station it does not stop at.
class RunPass {
  const RunPass({this.abs, this.delay, this.passed = false});

  /// The actual time once it has been timed there, else the expected one, as
  /// minutes from midnight of the run's first day.
  final int? abs;
  final int? delay;
  final bool passed;
}

/// Exactly where a running train is, with distances to the stations around it.
class RunPosition {
  const RunPosition({this.km, this.last, this.next, this.nextStop});

  /// Distance covered from the first station.
  final double? km;

  /// The station it is at or last passed; the next station on the line (halt
  /// or not); and the next one it halts at.
  final RunPoint? last, next, nextStop;

  factory RunPosition.fromJson(Map<String, dynamic> j) => RunPosition(
        km: _num(j['km']),
        last: RunPoint.read(j['last']),
        next: RunPoint.read(j['next']),
        nextStop: RunPoint.read(j['nextStop']),
      );
}

class RunPoint {
  const RunPoint({required this.code, required this.name, this.km, this.stops = false, this.away});
  final String code, name;

  /// The station's distance from the first station.
  final double? km;

  /// Whether the train halts here.
  final bool stops;

  /// How far the train is from it.
  final double? away;

  static RunPoint? read(Object? v) {
    if (v is! Map || _text(v['code']) == null) return null;
    return RunPoint(
      code: _text(v['code'])!,
      name: _text(v['name']) ?? _text(v['code'])!,
      km: _num(v['km']),
      stops: v['stops'] == true,
      away: _num(v['away']),
    );
  }
}

class RunStop {
  const RunStop(
      {required this.name, this.arrives, this.departs, this.delay, required this.state, this.day, this.code, this.platform});
  final String name;

  /// Station code, when the run gives one (RailCore does).
  final String? code;

  /// Expected platform, when the run gives one.
  final String? platform;

  /// HH:mm: the actual time once the train has been there, else the expected one.
  final String? arrives, departs;
  final int? delay;
  final RunState state;

  /// Day of the run, 1 being the day it left its first station.
  final int? day;

  /// [arrives] and [departs] as minutes from midnight of the run's first day,
  /// like [Stop.arrAbs], so they compare with the timetable.
  int? get arrivesAbs => _abs(arrives);
  int? get departsAbs => _abs(departs);

  int? _abs(String? hm) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(hm ?? '');
    if (m == null || day == null) return null;
    return (day! - 1) * 1440 + int.parse(m[1]!) * 60 + int.parse(m[2]!);
  }

  factory RunStop.fromJson(Map<String, dynamic> j) {
    final s = (_text(j['status']) ?? '').toLowerCase();
    return RunStop(
      name: _text(j['stationName']) ?? '',
      arrives: _text(j['arrives']),
      departs: _text(j['departs']),
      delay: _int(j['delayMin']),
      state: s == 'passed' ? RunState.passed : s == 'current' ? RunState.current : RunState.upcoming,
      day: _int(j['day']),
      code: _text(j['stationCode'])?.toUpperCase(),
      platform: _text(j['platform']),
    );
  }
}

/// Where a [TrainRun] puts the train on one of our timetables.
class RunPlace {
  const RunPlace({required this.state, this.halt, this.between, this.stop});

  /// notStarted, atHalt (at [halt]), left (somewhere after [halt]) or finished.
  final RunPlaceState state;

  /// Index into [Train.stops].
  final int? halt;

  /// The station named as the current place when it is not one of the
  /// train's halts ("Barbatpur"), to show instead of "Between A and B".
  final String? between;

  /// irctc.dev's own entry for [halt], with the actual times there.
  final RunStop? stop;
}

enum RunPlaceState { notStarted, atHalt, left, finished }

/// The run's stops matched to [train]'s, in order, by name: our stop index to
/// the run's entry for it. [nameOf] gives the English name of a station code.
Map<int, RunStop> matchStops(TrainRun run, Train train, String Function(String code) nameOf) {
  final ours = [for (final s in train.stops) _tokens(nameOf(s.code))];
  final found = <int, RunStop>{};
  var from = 0;
  for (final stop in run.stops) {
    // By code when the run has one, else by name.
    var best = stop.code == null ? -1 : train.stops.indexWhere((s) => s.code == stop.code, from);
    if (best < 0) {
      final want = _tokens(stop.name);
      var bestScore = 0;
      for (var i = from; i < ours.length; i++) {
        final sc = _score(want, ours[i]);
        if (sc > bestScore) {
          best = i;
          bestScore = sc;
        }
      }
    }
    if (best < 0) continue;
    from = best + 1;
    found[best] = stop;
  }
  return found;
}

/// Where the run puts the train on [train]'s stops. [nameOf] gives the
/// English name of a station code.
RunPlace? placeOnRoute(TrainRun run, Train train, String Function(String code) nameOf) {
  if (run.finished) return RunPlace(state: RunPlaceState.finished, halt: train.stops.length - 1);
  if (run.notStarted) return const RunPlace(state: RunPlaceState.notStarted, halt: 0);

  final ours = [for (final s in train.stops) _tokens(nameOf(s.code))];
  int? lastHalt; // our index of the last run stop passed or current
  RunStop? lastStop;
  for (final MapEntry(key: i, value: stop) in matchStops(run, train, nameOf).entries) {
    if (stop.state == RunState.upcoming) break;
    lastHalt = i;
    lastStop = stop;
  }
  if (lastHalt == null) return null;

  final here = run.currentLocation;
  final hereIsHalt = here != null && _score(_tokens(here), ours[lastHalt]) > 0;
  if (lastHalt == train.stops.length - 1) {
    return RunPlace(state: RunPlaceState.finished, halt: lastHalt, stop: lastStop);
  }
  if (hereIsHalt && run.standing) return RunPlace(state: RunPlaceState.atHalt, halt: lastHalt, stop: lastStop);
  return RunPlace(
    state: RunPlaceState.left,
    halt: lastHalt,
    between: here != null && !hereIsHalt ? here : null,
    stop: lastStop,
  );
}

/// The delay that puts our timetable estimate where the run says the train is,
/// as close as possible to the run's own delay.
int fitDelay(TrainRun run, RunPlace? place, Train train, DateTime journeyDate, DateTime now) {
  final start = DateTime(journeyDate.year, journeyDate.month, journeyDate.day);
  final m = now.difference(start).inSeconds / 60.0;
  // Before a run starts there is no delay for it, only the forecast at each stop.
  var want = run.delay ?? run.stops.map((s) => s.delay).nonNulls.firstOrNull ?? 0;
  if (place == null) return want.clamp(-60, 1440);
  final s = train.stops;
  // On the way with an exact distance: the delay that puts the timetable
  // there now, so the page shows the train where it really is.
  final km = run.position?.km;
  if (km != null && place.state == RunPlaceState.left && place.halt! + 1 < s.length) {
    final a = s[place.halt!], b = s[place.halt! + 1];
    final part = b.km > a.km ? ((km - a.km) / (b.km - a.km)).clamp(0.0, 1.0) : 0.0;
    want = (m - (a.depAbs + part * (b.arrAbs - a.depAbs))).round();
  }
  int lo = -100000, hi = 100000; // the delay must be in (lo, hi]
  switch (place.state) {
    case RunPlaceState.notStarted:
      lo = (m - s.first.depAbs).floor(); // still before its departure
    case RunPlaceState.atHalt:
      final k = place.halt!;
      lo = (m - s[k].depAbs).floor();
      hi = (m - s[k].arrAbs).floor();
    case RunPlaceState.left:
      final k = place.halt!;
      lo = (m - s[k + 1].arrAbs).floor();
      hi = (m - s[k].depAbs).floor();
    case RunPlaceState.finished:
      hi = (m - s.last.arrAbs).floor();
  }
  var d = want;
  if (d <= lo) d = lo + 1;
  if (d > hi) d = hi;
  return math.max(-60, math.min(1440, d));
}

// ---- names ----

const _same = {
  'junction': 'jn', 'jn': 'jn', 'jct': 'jn',
  'cantt': 'cantt', 'cant': 'cantt', 'cantonment': 'cantt',
  'terminus': 'trm', 'term': 'trm', 'terminal': 'trm', 'trm': 'trm',
  'road': 'rd', 'rd': 'rd', 'halt': 'hlt', 'hlt': 'hlt',
};
// Words many stations share: they only count when nothing else does.
const _common = {'jn', 'cantt', 'trm', 'rd', 'hlt', 'city', 'new', 'old', 'town', 'nagar', 'east', 'west', 'north',
  'south', 'central', 'main', 'stn', 'station'};

List<String> _tokens(String name) => name
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)'), ' ')
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .map((w) => _same[w] ?? w)
    .toList();

int _score(List<String> a, List<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a.join(' ') == b.join(' ')) return 1000;
  var score = 0;
  for (final x in a) {
    if (_common.contains(x) || x.length < 3) continue;
    for (final y in b) {
      if (_common.contains(y) || y.length < 3) continue;
      if (x == y) {
        score += 10 * x.length;
      } else if (x.length >= 4 && y.length >= 4 && (x.startsWith(y) || y.startsWith(x))) {
        score += 5 * math.min(x.length, y.length);
      }
    }
  }
  return score;
}

String? _text(Object? v) {
  if (v == null) return null;
  final s = '$v'.trim();
  return s.isEmpty || s == 'null' || s == 'N.A' || s == 'NA' ? null : s;
}

double? _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');

int? _int(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^\d-]'), ''));
