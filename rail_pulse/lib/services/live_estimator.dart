import 'dart:math' as math;

import '../models/models.dart';

enum LiveState { notStarted, atStation, running, arrived }

/// Where a train is (or should be) at a given moment.
class LivePosition {
  final LiveState state;

  /// Index of the stop the train is at, or the last stop it passed.
  final int lastIndex;

  /// Index of the next stop (null once arrived).
  final int? nextIndex;

  /// Fraction 0–1 of the way from [lastIndex] to [nextIndex].
  final double segmentProgress;

  /// Distance from origin, in km.
  final double km;

  /// Delay used for the estimate, in minutes.
  final int delay;

  /// Minutes until the next stop is reached (with delay applied).
  final int? minutesToNext;

  /// Absolute time the train should reach each stop, with delay applied.
  final List<DateTime> expectedArrivals;

  const LivePosition({
    required this.state,
    required this.lastIndex,
    required this.nextIndex,
    required this.segmentProgress,
    required this.km,
    required this.delay,
    required this.minutesToNext,
    required this.expectedArrivals,
  });
}

class LiveEstimator {
  /// Estimates position from the timetable. [journeyDate] is the date the train
  /// left its origin; [delay] shifts every timing by that many minutes.
  static LivePosition estimate(Train train, DateTime journeyDate, DateTime now, {int delay = 0}) {
    final start = DateTime(journeyDate.year, journeyDate.month, journeyDate.day);
    final m = now.difference(start).inSeconds / 60.0 - delay;
    final stops = train.stops;
    final expected =
        stops.map((s) => start.add(Duration(minutes: s.arrAbs + delay))).toList();

    LivePosition pos(LiveState st, int last, int? next, double f, double km) => LivePosition(
          state: st,
          lastIndex: last,
          nextIndex: next,
          segmentProgress: f,
          km: km,
          delay: delay,
          minutesToNext: next == null ? null : math.max(0, (stops[next].arrAbs - m).ceil()),
          expectedArrivals: expected,
        );

    if (m < stops.first.depAbs) {
      return pos(LiveState.notStarted, 0, stops.length > 1 ? 1 : null, 0, 0);
    }
    if (m >= stops.last.arrAbs) {
      return pos(LiveState.arrived, stops.length - 1, null, 1, stops.last.km.toDouble());
    }
    for (var i = 0; i < stops.length - 1; i++) {
      final s = stops[i], n = stops[i + 1];
      if (m >= s.arrAbs && m < s.depAbs) {
        return pos(LiveState.atStation, i, i + 1, 0, s.km.toDouble());
      }
      if (m >= s.depAbs && m < n.arrAbs) {
        final f = (m - s.depAbs) / (n.arrAbs - s.depAbs);
        return pos(LiveState.running, i, i + 1, f, s.km + f * (n.km - s.km));
      }
    }
    return pos(LiveState.arrived, stops.length - 1, null, 1, stops.last.km.toDouble());
  }

  /// Scheduled minutes (from journey-start midnight) at which the train should
  /// be [km] from its origin. Used to work out delay from a GPS fix.
  static double scheduledMinuteAtKm(Train train, double km) {
    final s = train.stops;
    if (km <= 0) return s.first.depAbs.toDouble();
    for (var i = 0; i < s.length - 1; i++) {
      if (km <= s[i + 1].km) {
        final f = (km - s[i].km) / math.max(1, s[i + 1].km - s[i].km);
        return s[i].depAbs + f * (s[i + 1].arrAbs - s[i].depAbs);
      }
    }
    return s.last.arrAbs.toDouble();
  }

  /// Picks the journey date that is "active" right now: the most recent start
  /// date (today or up to 3 days back) on which the train runs and has not yet
  /// arrived. Falls back to today.
  static DateTime activeJourneyDate(Train train, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final spanDays = (train.destination.arrAbs ~/ 1440) + 1;
    for (var back = 0; back <= spanDays; back++) {
      final d = today.subtract(Duration(days: back));
      if (!train.runsOn(d.weekday)) continue;
      final p = estimate(train, d, now);
      if (p.state != LiveState.arrived) {
        // Prefer a train that has already started over tomorrow's not-yet-started run.
        if (p.state == LiveState.notStarted && back == 0) {
          // Check whether an earlier run is still on the move.
          for (var b2 = 1; b2 <= spanDays; b2++) {
            final d2 = today.subtract(Duration(days: b2));
            if (train.runsOn(d2.weekday) &&
                estimate(train, d2, now).state != LiveState.arrived) {
              return d2;
            }
          }
        }
        return d;
      }
    }
    return today;
  }
}
