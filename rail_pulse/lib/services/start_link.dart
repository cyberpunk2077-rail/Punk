import 'package:flutter/material.dart';

import '../data/rail_repository.dart';
import '../screens/between_screen.dart';
import '../screens/stations_screen.dart';
import '../screens/train_detail_screen.dart';

/// The page a web address asks for, or null for the normal home page.
///
/// The website's search opens the app with one of:
///   `?from=JP&to=RTM&date=2026-12-25`  (date optional: today when missing)
///   `?train=12951`
///   `?station=KOTA`
Widget? pageForLink(RailRepository repo, Uri link) {
  final q = link.queryParameters;
  final from = repo.station(q['from'] ?? ''), to = repo.station(q['to'] ?? '');
  if (from != null && to != null && from.code != to.code) {
    final date = DateTime.tryParse(q['date'] ?? '');
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final day = date == null ? today : DateTime(date.year, date.month, date.day);
    final when = day.isAtSameMomentAs(today)
        ? When.today
        : day.isAtSameMomentAs(DateTime(n.year, n.month, n.day + 1))
            ? When.tomorrow
            : When.custom;
    return BetweenResultsScreen(from: from, to: to, when: when, custom: when == When.custom ? day : null);
  }
  final train = repo.train(q['train'] ?? '');
  if (train != null) return TrainDetailScreen(train: train);
  final station = repo.station(q['station'] ?? '');
  if (station != null) return StationTimetableScreen(station: station);
  return null;
}
