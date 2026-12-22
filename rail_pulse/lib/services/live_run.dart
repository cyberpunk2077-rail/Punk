import 'dart:math' as math;

import '../models/models.dart';

/// One run of a train as irctc.dev reports it (GET /api/v1/live/{no}?date=).
///
/// Its stops are the halts, named in English ("Itarsi Jn"), not coded. For
/// stops passed, `arrives`/`departs` are the actual times; for stops ahead,
/// the expected ones. The current place may be a station the train does not
/// stop at ("Barbatpur").
class TrainRun {
  const TrainRun({
    required this.trainNumber,
    this.currentLocation,
    this.locationStatus,
    this.delay,
    this.lastUpdated,
    required this.stops,
  });

  final String trainNumber;
  final String? currentLocation, locationStatus, lastUpdated;

  /// Minutes late now (negative: early); null before the start.
  final int? delay;
  final List<RunStop> stops;

  factory TrainRun.fromJson(Map<String, dynamic> j) {
    final list = j['stops'] is List ? j['stops'] as List : const [];
    return TrainRun(
      trainNumber: _text(j['trainNumber']) ?? '',
      currentLocation: _text(j['currentLocation']),
      locationStatus: _text(j['locationStatus'])?.toLowerCase(),
      delay: _int(j['currentDelayMin']),
      lastUpdated: _text(j['lastUpdated']),
      stops: [for (final s in list) if (s is Map<String, dynamic>) RunStop.fromJson(s)],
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

class RunStop {
  const RunStop({required this.name, this.arrives, this.departs, this.delay, required this.state});
  final String name;
  final String? arrives, departs;
  final int? delay;
  final RunState state;

  factory RunStop.fromJson(Map<String, dynamic> j) {
    final s = (_text(j['status']) ?? '').toLowerCase();
    return RunStop(
      name: _text(j['stationName']) ?? '',
      arrives: _text(j['arrives']),
      departs: _text(j['departs']),
      delay: _int(j['delayMin']),
      state: s == 'passed' ? RunState.passed : s == 'current' ? RunState.current : RunState.upcoming,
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

/// Matches the run's stops to [train]'s, in order, by name. [nameOf] gives the
/// English name of a station code.
RunPlace? placeOnRoute(TrainRun run, Train train, String Function(String code) nameOf) {
  if (run.finished) return RunPlace(state: RunPlaceState.finished, halt: train.stops.length - 1);
  if (run.notStarted) return const RunPlace(state: RunPlaceState.notStarted, halt: 0);

  final ours = [for (final s in train.stops) _tokens(nameOf(s.code))];
  int? lastHalt; // our index of the last run stop passed or current
  RunStop? lastStop;
  var from = 0;
  for (final stop in run.stops) {
    final want = _tokens(stop.name);
    var best = -1, bestScore = 0;
    for (var i = from; i < ours.length; i++) {
      final sc = _score(want, ours[i]);
      if (sc > bestScore) {
        best = i;
        bestScore = sc;
      }
    }
    if (best < 0) continue;
    from = best + 1;
    if (stop.state == RunState.upcoming) break;
    lastHalt = best;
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
  final want = run.delay ?? 0;
  if (place == null) return want.clamp(-60, 1440);
  final s = train.stops;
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

int? _int(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^\d-]'), ''));
