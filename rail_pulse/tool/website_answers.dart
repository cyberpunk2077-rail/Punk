// Writes the app's own answers to many questions, for website/tests/same_as_app.mjs
// to compare with the website's. Run from rail_pulse:
//   flutter test tool/website_answers.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/models/models.dart';
import 'package:rail_pulse/services/gps_locator.dart';
import 'package:rail_pulse/services/live_estimator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Short fingerprint of a long text (FNV-1a).
int fingerprint(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

String iso(DateTime d) => d.toIso8601String().substring(0, 10);
String hex(Color c) => '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

void main() {
  test('write answers', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    final now = DateTime(2026, 12, 23, 14, 37);
    final out = <String, Object?>{'now': '2026-12-23T14:37'};

    out['trains'] = [
      for (final t in repo.trains)
        fingerprint([
          t.number, t.name, t.type, t.days?.join(',') ?? 'null', t.perWeek, t.classes.join(','), t.classesTypical,
          t.infoSource, t.heritage, t.about,
          for (final s in t.stops) '${s.code} ${s.arr} ${s.dep} ${s.km}',
        ].join('|')),
    ];
    out['stations'] = fingerprint(
        [for (final s in repo.stations) '${s.code}|${s.name}|${s.state}|${s.hasLocation}'].join('\n'));

    const pairs = [
      'JP RTM', 'NDLS KOTA', 'NDLS MMCT', 'MAS SBC', 'JP SBC', 'KOTA PURI', 'ADI GHY', 'CSMT PUNE', 'PRYJ LKO',
      'NDLS NZM', 'ASR HYB', 'KLK SML', 'RMM NDLS', 'NJP SDAH',
    ];
    out['between'] = [
      for (final p in pairs)
        for (final (date, near) in [(DateTime(2026, 12, 23), true), (null, true), (DateTime(2026, 12, 26), false)])
            () {
              final [a, b] = p.split(' ');
              final direct = near ? repo.trainsBetweenNearby(a, b, date: date) : repo.trainsBetween(a, b, date: date);
              final chains = repo.connectingTrains(a, b, date: date, includeNearby: near, maxChanges: 3, limit: 15);
              return {
                'from': a, 'to': b, 'date': date == null ? null : iso(date), 'near': near,
                'direct': [for (final c in direct) '${c.train.number} ${c.from.code} ${c.to.code} ${c.from.depAbs} ${c.to.arrAbs}'],
                'chains': [
                  for (final j in chains)
                    '${j.totalMinutes} ${j.totalWaitMinutes} ${j.totalKm} ${j.legs.map((l) => '${l.train.number}:${l.from.code}-${l.to.code}').join(' ')}',
                ],
              };
            }(),
    ];
    out['nearby'] = {
      for (final c in ['NDLS', 'JP', 'KOTA', 'CSMT', 'HWH', 'MAS', 'SC', 'LKO', 'BPL', 'PUNE'])
        c: [for (final (s, km) in repo.nearbyStations(c)) '${s.code} $km'],
    };
    out['timetable'] = {
      for (final c in ['KOTA', 'NDLS', 'RTM', 'SML', 'PRYJ', 'HWH'])
        c: [for (final (t, s) in repo.stationTimetable(c)) '${t.number} ${s.arr} ${s.dep}']..sort(),
    };
    out['live'] = [
      for (var i = 0; i < repo.trains.length; i += 7)
        () {
          final t = repo.trains[i];
          final d = LiveEstimator.activeJourneyDate(t, now);
          final delay = i % 3 == 0 ? 0 : 25;
          final p = LiveEstimator.estimate(t, d, now, delay: delay);
          return '${t.number} ${iso(d)} $delay ${p.state.name} ${p.lastIndex} ${p.nextIndex} ${p.minutesToNext} '
              '${p.km.toStringAsFixed(1)} ${p.segmentProgress.toStringAsFixed(3)}';
        }(),
    ];
    out['passing'] = [
      for (var i = 0; i < repo.trains.length; i += 11)
        '${repo.trains[i].number} ${[
          for (var k = 0; k + 1 < repo.trains[i].stops.length; k++)
            repo.passingBetween(repo.trains[i].stops[k].code, repo.trains[i].stops[k + 1].code)
                .map((p) => '${p.code}${p.tag ?? ''}').join(','),
        ].join(';')}',
    ];
    out['gps'] = [
      for (final (n, lat, lng) in [('12951', 24.5, 75.2), ('12956', 25.2, 75.9), ('12301', 25.4, 83.0)])
        () {
          final t = repo.train(n)!;
          final f = GpsLocator.locate(repo, t, LiveEstimator.activeJourneyDate(t, now), lat, lng, now)!;
          return '$n $lat $lng ${f.segmentIndex} ${f.offRouteKm.toStringAsFixed(1)} ${f.delay}';
        }(),
    ];
    Map<String, Object?> searches(List<String> trains, List<String> stations) => {
      'trains': {for (final q in trains) q: [for (final t in repo.searchTrains(q)) t.number]},
      'stations': {for (final q in stations) q: [for (final s in repo.searchStations(q)) s.code]},
    };
    out['search'] = {'en': searches(['12951', '1011', 'raj', 'vande', 'kota', ''], ['jaip', 'ALD', 'pryj', 'rajasthan', 'new', '', 'zzzz'])};
    out['heritage'] = [for (final t in repo.heritageTrains) t.number];
    out['exceptions'] = [for (final e in repo.exceptions) '${e.trainNumber} ${e.kind.label} ${e.detail} ${e.demo}'];

    await repo.setLanguage('hi');
    (out['search'] as Map)['hi'] = searches(['राज', 'जयपुर'], ['जय', 'कोटा', 'नई']);
    out['hindi'] = fingerprint([
      for (final s in repo.stations) repo.stationTitle(s),
      for (final t in repo.trains) repo.trainName(t),
    ].join('\n'));

    out['colours'] = {
      for (final b in Brightness.values)
        b.name: () {
          final t = buildTheme(b), c = t.colorScheme;
          return {
            'primary': hex(c.primary), 'onPrimary': hex(c.onPrimary), 'primaryContainer': hex(c.primaryContainer),
            'onPrimaryContainer': hex(c.onPrimaryContainer), 'secondaryContainer': hex(c.secondaryContainer),
            'onSecondaryContainer': hex(c.onSecondaryContainer), 'tertiary': hex(c.tertiary),
            'tertiaryContainer': hex(c.tertiaryContainer), 'onTertiaryContainer': hex(c.onTertiaryContainer),
            'error': hex(c.error), 'errorContainer': hex(c.errorContainer), 'onErrorContainer': hex(c.onErrorContainer),
            'surface': hex(c.surface), 'onSurface': hex(c.onSurface), 'onSurfaceVariant': hex(c.onSurfaceVariant),
            'outline': hex(c.outline), 'outlineVariant': hex(c.outlineVariant),
            'surfaceContainerLow': hex(c.surfaceContainerLow), 'surfaceContainer': hex(c.surfaceContainer),
            'surfaceContainerHigh': hex(c.surfaceContainerHigh), 'surfaceContainerHighest': hex(c.surfaceContainerHighest),
            'page': hex(t.scaffoldBackgroundColor), 'card': hex(t.cardTheme.color!),
          };
        }(),
    };
    final f = File('../website/tests/app-answers.json')..createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(out));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
